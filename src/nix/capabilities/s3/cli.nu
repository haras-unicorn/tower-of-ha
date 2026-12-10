use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let s3_capability = r#'{{{TOH_CLI_S3}}}'# | from json

# Run s3cmd against the S3 store of the cluster, logged in as one of its users
def --wrapped "main s3" [
  --user: string # The user to log in as
  ...arguments: string # What s3cmd runs, like `ls s3://bucket`
] {
  toh-cli action {
    let logins = $s3_capability.logins
    let user = toh-cli pick "s3 user" ($logins | columns) --value $user
    let login = $logins | get $user
    if ($arguments | is-empty) {
      error make { msg: "Pass s3cmd a command, like ls" }
    }

    let keys = {
      AWS_ACCESS_KEY_ID: (toh-cli secret $login.accessKey)
      AWS_SECRET_ACCESS_KEY: (toh-cli secret $login.secretKey)
    }
    let endpoint = $"($s3_capability.host):($s3_capability.port)"

    (toh-cli execute $"Running s3cmd as ($user)"
      [
        s3cmd
        "--ssl"
        $"--host=($endpoint)"
        $"--host-bucket=($endpoint)"
        ...$arguments
      ]
      --environment $keys)
  }
}
