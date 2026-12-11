use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let shell_capability = r#'{{{TOH_CLI_SHELL}}}'# | from json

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
    let remote = $command
      | each { |argument| $argument | shell-quote }
      | str join " "

    (toh-cli execute $"Running ($command | first) on ($machine.name)"
      [ssh ...(shell-options "-p") $machine.login "--" $remote])
  }
}

# Copy a file from or to a machine of the cluster with scp, as the user of the
# cluster; a remote path is `<machine>:<path>`, like `node1:/etc/hostname`
def --wrapped "main shell copy" [
  from: string # What to copy
  to: string # Where to copy it to
  ...arguments: string # More for scp, like `-r`
] {
  toh-cli action {
    let source = shell-location $from
    let destination = shell-location $to

    (toh-cli execute $"Copying ($from) to ($to)"
      [scp ...(shell-options "-P") ...$arguments $source $destination])
      | ignore
  }
}

def shell-machine [name?: string]: nothing -> record {
  let machines = $shell_capability.machines
  let name = toh-cli pick "machine" ($machines | columns) --value $name
  let machine = $machines | get $name
  { name: $name, login: $"($machine.user)@($machine.address)" }
}

# A path on a machine of the cluster as scp takes it, or the path as it is
# when it names no machine of the cluster
def shell-location [location: string]: nothing -> string {
  let parts = $location | split row --number 2 ":"
  let names = $shell_capability.machines | columns
  if ($parts | length) == 2 and ($parts.0 in $names) {
    $"((shell-machine $parts.0).login):($parts.1)"
  } else {
    $location
  }
}

# NOTE: BatchMode, so that ssh fails instead of asking for a password or about
# a host it does not know, which the CLI cannot answer
def shell-options [port_flag: string]: nothing -> list<string> {
  [$port_flag ($shell_capability.port | into string) -o BatchMode=yes]
}

# NOTE: ssh joins the command into one line for the shell of the remote
# machine, so every argument is quoted for it, to arrive as it was given
def shell-quote []: string -> string {
  $"'($in | str replace --all "'" "'\\''")'"
}
