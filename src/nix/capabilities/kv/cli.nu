use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let kv_capability = r#'{{{TOH_CLI_KV}}}'# | from json

# Run valkey-cli against the kv store of the cluster, logged in as one of its
# users; without arguments, it opens a session of valkey-cli
def --wrapped "main kv" [
  --user: string # The user to log in as
  ...arguments: string # What valkey-cli runs, like `ping`
] {
  toh-cli action {
    let logins = $kv_capability.logins
    let user = toh-cli pick "kv user" ($logins | columns) --value $user
    let login = $logins | get $user

    let tls = if $kv_capability.protocol == "rediss" {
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

    let command = [
      valkey-cli
      "-h" $kv_capability.host
      "-p" ($kv_capability.port | into string)
      "--user" $user
      ...$tls
    ]

    if ($arguments | is-empty) {
      (toh-cli interact $"Opening a session of valkey-cli as ($user)" $command
        --environment $password)
    } else {
      (toh-cli execute $"Running valkey-cli as ($user)"
        [...$command ...$arguments]
        --environment $password)
    }
  }
}
