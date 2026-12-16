use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let email_capability = r#'{{{TOH_CLI_EMAIL}}}'# | from json

# Run Himalaya against the email of the cluster, logged in as one of its users
def --wrapped "main email" [
  --user: string # The user to log in as
  ...arguments: string # What Himalaya runs, like `envelope list`
] {
  toh-cli action {
    let logins = $email_capability.logins
    let user = toh-cli pick "email user" ($logins | columns) --value $user
    let login = $logins | get $user
    if ($arguments | is-empty) {
      error make {
        msg: "Himalaya has no session of its own, pass it a command"
      }
    }

    let settings = himalaya-settings $user $login.address
    let path = toh-cli private-file "himalaya.toml" ($settings | to toml)
    let password = {
      TOH_CLI_EMAIL_PASSWORD: (toh-cli external secret "email-password"
        $login.password)
    }

    let printed = (toh-cli external execute "email-command"
      $"Running Himalaya as ($user)"
      [himalaya --config $path ...$arguments]
      --subject $user
      --environment $password)
    (toh-cli output "email-command"
      { what: $"Himalaya as ($user)", output: $printed }
      --subject $user --pipe output)
  }
}

# NOTE: Himalaya reads the password from a command, which reads it from the
# environment of Himalaya, so the file of the settings holds no secret
def himalaya-settings [user: string, address: string]: nothing -> record {
  let server = $email_capability
  let sasl = {
    plain: {
      username: $address
      password: { command: "printenv TOH_CLI_EMAIL_PASSWORD" }
    }
  }
  let account = {
    default: true
    email: $address
    display-name: $user
    imap: {
      server: $"imaps://($server.imap.host):($server.imap.port)"
      sasl: $sasl
    }
    smtp: {
      server: $"smtps://($server.submission.host):($server.submission.port)"
      sasl: $sasl
    }
  }
  { accounts: { ($user): $account } }
}
