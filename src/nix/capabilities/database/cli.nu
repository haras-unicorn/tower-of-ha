use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let database_capability = r#'{{{TOH_CLI_DATABASE}}}'# | from json

# Run usql against the database of the cluster, logged in as one of its users
def --wrapped "main database" [
  --user: string # The user to log in as
  --database: string # The database to use, by default the one of the user
  ...arguments: string # What usql runs, like `-c 'select 1'`
] {
  toh-cli action {
    let logins = $database_capability.logins
    let user = toh-cli pick "database user" ($logins | columns) --value $user
    if ($arguments | is-empty) {
      error make {
        msg: "A session of usql is not there yet, pass it a command, like -c"
      }
    }

    let name = $database | default ($logins | get $user | get database)
    let connection = database-connection $user $name

    (toh-cli execute $"Running usql as ($user) on ($name)"
      [usql $connection.url ...$arguments]
      --environment $connection.environment)
  }
}

# Back up every database of the cluster, each as a dump of its own, into the
# repository of the backups, and open the backup again to check that every
# dump reads
def "main backup database" [
  --repository: string # The repository, the one of the cluster by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let user = database-backup-user
    let names = database-names $user
    let directory = toh-cli private-directory "backup-database"

    let snapshot = toh-cli change "Backing up the databases" {
      for name in $names {
        let connection = database-connection $user $name
        (toh-cli execute $"Dumping ($name)"
          [pg_dump --format=custom
            --file ($directory | path join $"($name).dump")
            --dbname $connection.url]
          --environment $connection.environment)
          | ignore
      }

      toh-cli backup "database" $directory {|opened|
        for dump in (glob ($opened | path join "*.dump")) {
          (toh-cli execute $"Reading the dump ($dump | path basename)"
            [pg_restore --list $dump])
            | ignore
        }
      }
    }

    { snapshot: $snapshot, databases: $names }
  }
}

# Restore the databases of the cluster from a backup: every database of the
# backup, or only one, which gets back what it held then, and loses what was
# written since; a database the backup holds that is gone is made again
def "main restore database" [
  --repository: string # The repository, the one of the cluster by default
  --snapshot: string = "latest" # The backup, the latest by default
  --database: string # Only this database, every one of the backup by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let user = database-backup-user
    let which = $database | default "every database"
    let what = $"Restoring ($which) from the backup ($snapshot)"

    let restored = toh-cli change --destructive $what {
      let opened = toh-cli restore-backup "database" $snapshot
      let dumps = glob ($opened | path join "*.dump")
        | each {|dump| { name: ($dump | path parse | get stem), dump: $dump } }
        | where {|found| $database == null or $found.name == $database }
      if ($dumps | is-empty) {
        error make { msg: $"The backup ($snapshot) holds no ($which)" }
      }

      for found in $dumps {
        database-create $user $found.name
        let connection = database-connection $user $found.name
        # NOTE: in one transaction, so that a restore that fails leaves the
        # database as it was
        (toh-cli execute $"Restoring ($found.name)"
          [pg_restore --clean --if-exists --single-transaction --exit-on-error
            --dbname $connection.url $found.dump]
          --environment $connection.environment)
          | ignore
      }
      $dumps | get name
    }

    { snapshot: $snapshot, databases: $restored }
  }
}

# The URL of a database for a user of the logins, with its certificates, and
# the environment that holds the password of the user
def --env database-connection [user: string, name: string]: nothing -> record {
  let login = $database_capability.logins | get $user
  let parameters = {
    sslmode: "verify-full"
    sslrootcert: (toh-cli secret-file $login.authority)
    sslcert: (toh-cli secret-file $login.certificate)
    sslkey: (toh-cli secret-file $login.key)
  }
  let server = $database_capability
  let address = $"($server.host):($server.port)"
  {
    url: (
      $"($server.protocol)://($user)@($address)/($name)"
      + $"?($parameters | url build-query)"
    )
    environment: { PGPASSWORD: (toh-cli secret $login.password) }
  }
}

def database-backup-user []: nothing -> string {
  let user = $database_capability.backup.user
  if $user == null {
    error make { msg: "The database of the cluster has no backups" }
  }
  $user
}

# The databases a backup holds: every one but the templates and those of the
# implementation itself
def --env database-names [user: string]: nothing -> list<string> {
  let connection = database-connection $user ($database_capability.logins | get $user | get database)
  (toh-cli execute "Listing the databases"
    [psql --no-psqlrc --tuples-only --no-align
      --command "select datname from pg_database where not datistemplate"
      $connection.url]
    --environment $connection.environment)
    | lines
    | where {|name| $name != "" and $name not-in $database_capability.backup.skip }
}

# Makes a database that is not there, empty, for a restore to fill
def --env database-create [user: string, name: string] {
  let connection = database-connection $user ($database_capability.logins | get $user | get database)
  let literal = $name | str replace --all "'" "''"
  let statement = (
    $"select format\('create database %I', '($literal)'\)"
    + $" where not exists \(select from pg_database where datname = '($literal)'\)"
    + "\\gexec\n"
  )
  (toh-cli execute $"Making ($name) if it is not there"
    [psql --no-psqlrc --set ON_ERROR_STOP=1 $connection.url]
    --stdin $statement
    --environment $connection.environment)
    | ignore
}
