let config_template = r#'{{{TOH_FORGEJO_RUNNER_CONFIG_TEMPLATE}}}'#
let config_path = r#'{{{TOH_FORGEJO_RUNNER_CONFIG_PATH}}}'#
let secret_path = r#'{{{TOH_FORGEJO_RUNNER_SECRET}}}'#
let user = r#'{{{TOH_FORGEJO_RUNNER_USER}}}'#
let group = r#'{{{TOH_FORGEJO_RUNNER_GROUP}}}'#

def "main" [] {
  let secret = open --raw $secret_path | str trim

  (mustache-renderer
    --variables (
      {
        TOH_FORGEJO_RUNNER_ID: (runner id $secret)
        TOH_FORGEJO_RUNNER_SECRET: $secret
      } | to toml
    )
    --template $config_template
    --out $config_path
    --chmod 400
    --chown $"($user):($group)")
}

# The id Forgejo gives a runner that it registers with a shared secret: the
# bytes of the first 16 characters of the secret, as a UUID
def "runner id" [secret: string] {
  let hex = $secret | str substring 0..<16 | encode hex | str downcase
  [
    ($hex | str substring 0..<8)
    ($hex | str substring 8..<12)
    ($hex | str substring 12..<16)
    ($hex | str substring 16..<20)
    ($hex | str substring 20..<32)
  ] | str join "-"
}
