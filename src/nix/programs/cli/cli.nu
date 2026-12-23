use toh-cli

let version = r#'{{{TOH_CLI_VERSION}}}'#

# Get help from ToH CLI
def main []: nothing -> nothing {
  exec nu -c $"(application file) --help"
}

# Get help from ToH CLI
def "main help" []: nothing -> nothing {
  exec nu -c $"(application file) --help"
}

# Get ToH CLI name and version
def "main version" [] {
  toh-cli action {
    toh-cli output "version" {
      name: (application name)
      version: (application version)
    }
  }
}

# Run a command with its result in JSON
def --wrapped "main json" [...arguments: string] {
  toh-cli rerun (application file) TOH_CLI_OUTPUT json ...$arguments
}

# Run a command with its result in YAML
def --wrapped "main yaml" [...arguments: string] {
  toh-cli rerun (application file) TOH_CLI_OUTPUT yaml ...$arguments
}

# Run a command with its result in TOML
def --wrapped "main toml" [...arguments: string] {
  toh-cli rerun (application file) TOH_CLI_OUTPUT toml ...$arguments
}

# Run a command that makes destructive changes without asking first
def --wrapped "main yes" [...arguments: string] {
  toh-cli rerun (application file) TOH_CLI_CHANGES yes ...$arguments
}

# Run a command that changes nothing and shows what it would change
def --wrapped "main dry-run" [...arguments: string] {
  toh-cli rerun (application file) TOH_CLI_CHANGES dry-run ...$arguments
}

# Run a command for a script: no questions, no log file, the log on stderr
def --wrapped "main script" [...arguments: string] {
  toh-cli rerun (application file) TOH_CLI_INTERACTION script ...$arguments
}

# NOTE: the help of the script lists every command whose name starts with its
# name, `toh`, as one of its commands, so the commands for the script itself
# are named apart from it

# The name of the script, like `toh`
def "application name" [] {
  $env.CURRENT_FILE | path basename
}

# The file of the script, which runs it again
def "application file" [] {
  $env.CURRENT_FILE
}

def "application version" [] {
  $version
}
