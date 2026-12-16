use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let alerts_capability = r#'{{{TOH_CLI_ALERTS}}}'# | from json

# Run amtool against the alerts of the cluster, which speak the API of
# Alertmanager, like `toh alerts silence add alertname=DiskFull`; without
# arguments, it lists the alerts that fire
#
# NOTE: amtool takes the CA only from a file of HTTP settings
def --wrapped "main alerts" [
  ...arguments: string # What amtool runs, like `alert query`
] {
  toh-cli action {
    let arguments = if ($arguments | is-empty) {
      [alert query]
    } else {
      $arguments
    }
    let authority = (toh-cli external secret-file "alerts-authority"
      $alerts_capability.authority)
    let settings = (toh-cli private-file "amtool-http.yaml"
      ({ tls_config: { ca_file: $authority } } | to yaml))

    let printed = (toh-cli external execute "alerts-command"
      $"Running amtool ($arguments | first)"
      [amtool
        $"--alertmanager.url=($alerts_capability.url)"
        $"--http.config.file=($settings)"
        ...$arguments])
    (toh-cli output "alerts-command"
      { what: $"amtool ($arguments | str join ' ')", output: $printed }
      --pipe output)
  }
}
