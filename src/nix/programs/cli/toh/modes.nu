use toh-cli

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
