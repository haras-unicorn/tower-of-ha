use toh *

let config_template = r#'{{{TOH_FORGEJO_RUNNER_CONFIG_TEMPLATE}}}'#
let config_path = r#'{{{TOH_FORGEJO_RUNNER_CONFIG_PATH}}}'#
let secret = r#'{{{TOH_FORGEJO_RUNNER_SECRET}}}'#
let machine_name = r#'{{{TOH_FORGEJO_RUNNER_MACHINE_NAME}}}'#
let user = r#'{{{TOH_FORGEJO_RUNNER_USER}}}'#
let group = r#'{{{TOH_FORGEJO_RUNNER_GROUP}}}'#
let db = r#'{{{TOH_FORGEJO_RUNNER_DB_INSTANCE}}}'# | from json
let retries = r#'{{{TOH_FORGEJO_RUNNER_RETRIES}}}'# | from json

def "main" [] {
  let id = runner id

  (mustache-renderer
    --variables (
      {
        TOH_FORGEJO_RUNNER_ID: $id
        TOH_FORGEJO_RUNNER_SECRET: (open --raw $secret)
      } | to toml
    )
    --template $config_template
    --out $config_path
    --chmod 400
    --chown $"($user):($group)")

  # The id that Forgejo gave the runner of this machine
  def "runner id" [] {
    let output = (
      retry $"Fetching the runner id of ($machine_name)" $retries {
        (
          timeout $"($retries.timeout)s"
            usql (open --raw $db.url) --json -c $"
              SELECT id
              FROM __toh_action_runners
              WHERE name = '($machine_name)'
            "
        ) | complete
      } --until { |output|
        if $output.exit_code == 0 {
          ($output.stdout | from json | length) == 1
        } else {
          false
        }
      }
    )

    $output.stdout | from json | first | get id
  }
}
