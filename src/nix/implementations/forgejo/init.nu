use toh *

let config = r#'{{{TOH_FORGEJO_CONFIG}}}'#
let base_url = r#'{{{TOH_FORGEJO_OAUTH_BASE_URL}}}'#
let client_secret = r#'{{{TOH_FORGEJO_OAUTH_CLIENT_SECRET}}}'#
let db = r#'{{{TOH_FORGEJO_DB_INSTANCE}}}'# | from json
let runners = r#'{{{TOH_FORGEJO_RUNNERS}}}'# | from json
let retries = r#'{{{TOH_FORGEJO_RETRIES}}}'# | from json

# NOTE: Nushell runs the subcommands of main only when main itself exists
def main [] {}

# Adds the login source of the OIDC provider, unless it is there already
def "main auth" [] {
  let sources = retry "Listing the login sources" $retries {
    (
      timeout $"($retries.timeout)s"
        forgejo admin auth list
          --config $config
    ) | complete
  }
  print $sources.stdout

  if ($sources.stdout | str contains "forgejo") {
    print "The login source is there already"
    return
  }

  retry "Adding the login source" $retries {
    (
      timeout $"($retries.timeout)s"
        forgejo admin auth add-oauth
          --config $config
          $"--auto-discover-url=($base_url)/.well-known/openid-configuration"
          --name=forgejo
          --provider=openidConnect
          --key=forgejo
          $"--secret=(open --raw $client_secret)"
          --scopes='openid email profile groups'
    ) | complete
  } --until { |output|
    (
      $output.exit_code == 0
      or ($output.stderr | str contains "login source already exists")
    )
  } | ignore
}

# Registers the runner of every machine that runs one, and records the id
# Forgejo gave it, where the runner finds it
def "main actions" [] {
  for runner in $runners {
    let registered = retry $"Registering the runner ($runner.name)" $retries {
      (
        timeout $"($retries.timeout)s"
          forgejo forgejo-cli actions register
            --config $config
            --name $runner.name
            --secret (open --raw $runner.secret)
      ) | complete
    }
    let id = $registered.stdout | str trim

    retry $"Recording the runner ($runner.name)" $retries {
      (
        timeout $"($retries.timeout)s"
          usql (open --raw $db.url) -c $"
            INSERT INTO __toh_action_runners \(name, id\)
            VALUES \('($runner.name)', '($id)'\)
            ON CONFLICT \(name\)
            DO UPDATE SET id = '($id)'
          "
      ) | complete
    } | ignore
  }
}
