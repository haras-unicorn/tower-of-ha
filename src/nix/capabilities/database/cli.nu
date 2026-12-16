use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let database_capability = r#'{{{TOH_CLI_DATABASE}}}'# | from json

# Run usql against the database of the cluster, logged in as one of its users;
# without arguments, it opens a session of usql
def --wrapped "main database" [
  --user: string # The user to log in as
  --database: string # The database to use, by default the one of the user
  ...arguments: string # What usql runs, like `-c 'select 1'`
] {
  toh-cli action {
    let logins = $database_capability.logins
    let user = toh-cli pick "database user" ($logins | columns) --value $user
    let name = $database | default ($logins | get $user | get database)
    let connection = database-connection $user $name

    if ($arguments | is-empty) {
      (toh-cli external interact "database-session"
        $"Opening a session of usql as ($user) on ($name)"
        [usql $connection.url]
        --subject $name
        --environment $connection.environment)
    } else {
      let printed = (toh-cli external execute "database-command"
        $"Running usql as ($user) on ($name)"
        [usql $connection.url ...$arguments]
        --subject $name
        --environment $connection.environment)
      (toh-cli output "database-command"
        { what: $"usql as ($user) on ($name)", output: $printed }
        --subject $name --pipe output)
    }
  }
}

# Back up every database of the cluster, each as a dump of its own that goes
# straight into the repository of the backups, and read every dump again to
# check that it restores
def "main backup database" [
  --repository: string # The repository, the one of the cluster by default
  --backup: string # The backup it is a part of, a new one by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let backup = $backup | default (toh-cli backup-id)
    let user = database-backup-user
    let names = database-names $user

    toh-cli change "Backing up the databases" {
      for name in $names {
        let connection = database-connection $user $name
        let file = $"($name).dump"
        let snapshot = (toh-cli external backup-stream "database-backup-dump"
          "database" $backup $file
          [pg_dump --format=custom --dbname $connection.url]
          --environment $connection.environment)
        (toh-cli external restore-stream "database-backup-check"
          $"Reading the dump of ($name) again"
          $snapshot $"/($file)" [pg_restore --file /dev/null]
          --subject $name)
      }
      (toh-cli output "backup-database" { backup: $backup, databases: $names }
        --subject $backup)
    }
  }
}

# Restore the databases of the cluster from a backup: every database of the
# backup, or only one, which gets back what it held then, and loses what was
# written since; a database the backup holds that is gone is made again
def "main restore database" [
  --repository: string # The repository, the one of the cluster by default
  --backup: string = "latest" # The backup, the latest by default
  --database: string # Only this database, every one of the backup by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let user = database-backup-user
    let which = $database | default "every database"
    let what = $"Restoring ($which) from the backup ($backup)"

    toh-cli change --destructive ($database | default "database") $what {
      let dumps = (toh-cli external backup-snapshots "database-restore-backup"
        "database" $backup)
        | each {|snapshot|
            let file = $snapshot.paths | first
            { name: ($file | path parse | get stem), file: $file, id: $snapshot.id }
          }
        | where {|dump| $database == null or $dump.name == $database }
      if ($dumps | is-empty) {
        error make { msg: $"The backup ($backup) holds no ($which)" }
      }

      for dump in $dumps {
        database-create $user $dump.name
        let connection = database-connection $user $dump.name
        # NOTE: in one transaction, so that a restore that fails leaves the
        # database as it was
        (toh-cli external restore-stream "database-restore-dump"
          $"Restoring ($dump.name)" $dump.id $dump.file
          [pg_restore --clean --if-exists --single-transaction --exit-on-error
            --dbname $connection.url]
          --subject $dump.name
          --environment $connection.environment)
      }
      (toh-cli output "restore-database"
        { backup: $backup, databases: ($dumps | get name) }
        --subject $backup)
    }
  }
}

# The URL of a database for a user of the logins, with its certificates, and
# the environment that holds the password of the user
def --env database-connection [user: string, name: string]: nothing -> record {
  let login = $database_capability.logins | get $user
  let parameters = {
    sslmode: "verify-full"
    sslrootcert: (toh-cli external secret-file "database-authority"
      $login.authority)
    sslcert: (toh-cli external secret-file "database-certificate"
      $login.certificate)
    sslkey: (toh-cli external secret-file "database-key" $login.key)
  }
  let server = $database_capability
  let address = $"($server.host):($server.port)"
  {
    url: (
      $"($server.protocol)://($user)@($address)/($name)"
      + $"?($parameters | url build-query)"
    )
    environment: {
      PGPASSWORD: (toh-cli external secret "database-password" $login.password)
    }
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
  (toh-cli external execute "database-names" "Listing the databases"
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
  (toh-cli external execute "database-create"
    $"Making ($name) if it is not there"
    [psql --no-psqlrc --set ON_ERROR_STOP=1 $connection.url]
    --subject $name
    --stdin $statement
    --environment $connection.environment)
    | ignore
}
