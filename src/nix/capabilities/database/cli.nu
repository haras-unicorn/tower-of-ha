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
    let login = $logins | get $user
    if ($arguments | is-empty) {
      error make {
        msg: "A session of usql is not there yet, pass it a command, like -c"
      }
    }

    let name = $database | default $login.database
    let parameters = {
      sslmode: "verify-full"
      sslrootcert: (toh-cli secret-file $login.authority)
      sslcert: (toh-cli secret-file $login.certificate)
      sslkey: (toh-cli secret-file $login.key)
    }
    let server = $database_capability
    let address = $"($server.host):($server.port)"
    let url = (
      $"($server.protocol)://($user)@($address)/($name)"
      + $"?($parameters | url build-query)"
    )
    let password = { PGPASSWORD: (toh-cli secret $login.password) }

    (toh-cli execute $"Running usql as ($user) on ($name)"
      [usql $url ...$arguments]
      --environment $password)
  }
}
