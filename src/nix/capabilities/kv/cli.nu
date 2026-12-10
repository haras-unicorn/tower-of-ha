use cli

let kv = r#'{{{TOH_KV}}}'# | from json

# Run valkey-cli against the kv store of the cluster, logged in as one of its
# users
def --wrapped "main kv" [
  --user: string # The user to log in as
  ...arguments: string # What valkey-cli runs, like `ping`
] {
  cli action {
    let user = cli pick "kv user" ($kv.logins | columns) --value $user
    let login = $kv.logins | get $user
    if ($arguments | is-empty) {
      error make {
        msg: (
          "A session of valkey-cli is not there yet, pass it a command,"
          + " like ping"
        )
      }
    }

    let tls = if $kv.protocol == "rediss" {
      [
        "--tls"
        "--cacert" (cli secret-file $login.authority)
        "--cert" (cli secret-file $login.certificate)
        "--key" (cli secret-file $login.key)
      ]
    } else {
      []
    }
    let password = if $login.password == null {
      {}
    } else {
      { VALKEYCLI_AUTH: (cli secret $login.password) }
    }

    (cli execute $"Running valkey-cli as ($user)"
      [
        valkey-cli
        "-h" $kv.host
        "-p" ($kv.port | into string)
        "--user" $user
        ...$tls
        ...$arguments
      ]
      --environment $password)
  }
}
