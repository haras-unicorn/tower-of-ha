use toh-cli

let kv = r#'{{{TOH_KV}}}'# | from json

# Run valkey-cli against the kv store of the cluster, logged in as one of its
# users
def --wrapped "main kv" [
  --user: string # The user to log in as
  ...arguments: string # What valkey-cli runs, like `ping`
] {
  toh-cli action {
    let user = toh-cli pick "kv user" ($kv.logins | columns) --value $user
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
        "--cacert" (toh-cli secret-file $login.authority)
        "--cert" (toh-cli secret-file $login.certificate)
        "--key" (toh-cli secret-file $login.key)
      ]
    } else {
      []
    }
    let password = if $login.password == null {
      {}
    } else {
      { VALKEYCLI_AUTH: (toh-cli secret $login.password) }
    }

    (toh-cli execute $"Running valkey-cli as ($user)"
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
