use toh-cli

let version = r#'{{{TOH_CLI_VERSION}}}'#

# Get ToH CLI name and version
def "main version" [] {
  toh-cli action {
    toh-cli output "version" {
      name: (application name)
      version: (application version)
    }
  }
}

def "application version" [] {
  $version
}
