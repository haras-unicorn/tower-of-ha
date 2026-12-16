use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let shell_capability = r#'{{{TOH_CLI_SHELL}}}'# | from json

# Open a shell on a machine of the cluster through ssh, as the user of the
# cluster, with the key and known hosts it has in ~/.ssh
def "main shell" [
  --machine: string # The machine to open it on
] {
  toh-cli action {
    let machine = shell-machine $machine
    (toh-cli external interact "shell-session"
      $"Opening a shell on ($machine.name)"
      [ssh ...(toh-cli ssh-options $shell_capability.port)
        (toh-cli ssh-login $machine)]
      --subject $machine.name)
  }
}

# Run a command on a machine of the cluster through ssh, as the user of the
# cluster, with the key and known hosts it has in ~/.ssh
def --wrapped "main shell command" [
  --machine: string # The machine to run it on
  ...command: string # The command and its arguments, like `cat /etc/hostname`
] {
  toh-cli action {
    if ($command | is-empty) {
      error make { msg: "Pass a command to run, like cat /etc/hostname" }
    }
    let machine = shell-machine $machine
    let printed = (toh-cli external remote "shell-command"
      $"Running ($command | first) on ($machine.name)"
      $machine $shell_capability.port $command)
    (toh-cli output "shell-command"
      { what: $"($command | first) on ($machine.name)", output: $printed }
      --subject $machine.name --pipe output)
  }
}

# Copy a file from or to a machine of the cluster with scp, as the user of the
# cluster; a remote path is `<machine>:<path>`, like `node1:/etc/hostname`
def "main shell copy" [
  from?: string # What to copy, asked for when missing
  to?: string # Where to copy it to, asked for when missing
  --recursive # Copy a folder with everything in it
] {
  toh-cli action {
    let from = toh-cli ask "what to copy, like node1:/etc/hostname" --value $from
    let to = toh-cli ask "where to copy it to, like ./hostname" --value $to
    let source = shell-location $from
    let destination = shell-location $to

    (toh-cli external execute "shell-copy" $"Copying ($from) to ($to)"
      [scp ...(toh-cli ssh-options $shell_capability.port --copy)
        ...(if $recursive { [-r] } else { [] }) $source $destination])
      | ignore
    toh-cli output "shell-copy" { from: $from, to: $to }
  }
}

def shell-machine [name?: string]: nothing -> record {
  let machines = $shell_capability.machines
  let name = toh-cli pick "machine" ($machines | columns) --value $name
  $machines | get $name | merge { name: $name }
}

# A path on a machine of the cluster as scp takes it, or the path as it is
# when it names no machine of the cluster
def shell-location [location: string]: nothing -> string {
  let parts = $location | split row --number 2 ":"
  let names = $shell_capability.machines | columns
  if ($parts | length) == 2 and ($parts.0 in $names) {
    $"(toh-cli ssh-login (shell-machine $parts.0)):($parts.1)"
  } else {
    $location
  }
}
