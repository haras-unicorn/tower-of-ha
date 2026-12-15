# Everything of the CLI that reaches the system outside of it: the programs it
# runs, the mounts it asks about and the files sops installed. The rest of
# `toh-cli` goes through these and nothing else, so that `dev preview` swaps
# this module for one that answers with fake data and runs the real commands
# against it.
#
# Each takes the id of its call site and its subject, like the machine it is
# about, which only the fake reads, to pick its answer. They run with the
# environment their caller gives them, which already holds what the program
# gets and nothing of the state of the run.

# Runs a program to its end with what it reads on stdin, and returns what it
# printed and its exit code.
export def execute [
  id: string # The id of the call site, like "status-systemd"
  subject: any # What the call is about, like a machine, or null
  command: list<string> # The program and its arguments
  stdin: string # What the program reads
]: nothing -> record<stdout: string, stderr: string, exit_code: int> {
  $stdin
    | run-external ($command | first) ...($command | skip 1)
    | complete
}

# Runs a program with the terminal handed over, its stdin, stdout and stderr,
# and returns its exit code.
#
# NOTE: a program that is no last statement and whose output goes into no pipe
# gets the terminal
export def execute-attached [
  id: string # The id of the call site, like "shell-session"
  subject: any # What the call is about, like a machine, or null
  command: list<string> # The program and its arguments
]: nothing -> int {
  try {
    run-external ($command | first) ...($command | skip 1)
    0
  } catch {
    $env.LAST_EXIT_CODE
  }
}

# Whether something is mounted at the path.
export def mounted-at [
  id: string # The id of the call site, like "s3-backup-mount"
  subject: any # What the call is about, like a machine, or null
  path: string # The path, like a folder of `mount-directory`
]: nothing -> bool {
  open --raw /proc/self/mountinfo
    | lines
    | any {|line| ($line | split row " " | get 4) == $path }
}

# What a file that sops installed holds, like a secret.
export def read-file [
  id: string # The id of the call site, like "kv-password"
  subject: any # What the call is about, like the key of the secret
  path: string # The path of the file
]: nothing -> string {
  open --raw $path
}
