# The core of the `toh` CLI, which its commands build on with `use toh-cli`. A
# command is one action, whose body runs through `toh-cli action`: it reads
# with `toh-cli external execute` and `toh-cli external secret`, changes with
# `toh-cli change`, which a dry run skips, and asks for what is missing with
# `toh-cli pick`, `toh-cli ask` and `toh-cli ask-secret`. `toh-cli action` then
# shows the result in the output mode, or what went wrong in a way a person can
# read.
# Everything goes to one log file of the run, in logfmt, with every secret
# redacted.
#
# The modes are environment variables, which the commands that enter a mode
# set with `toh-cli rerun`:
#
# - `TOH_CLI_OUTPUT`: `text` (the default), `json`, `yaml` or `toml`
# - `TOH_CLI_CHANGES`: `ask` (the default), `yes` or `dry-run`
# - `TOH_CLI_INTERACTION`: `terminal` (the default) or `script`, for no prompts
#   and no log file, with the log lines on stderr
#
# The tests set two more: `TOH_CLI_SECRET_SOURCE` to `sops`, so that the CLI
# reads the secrets that sops installed on its machine instead of asking
# the secret store of the secrets capability, which is the default, and
# `TOH_CLI_ROOT` to `true`, so that it runs as root, which can read them. A
# secret is named by its key in cryl, like `valkey-admin-pass`, for both
# sources: in sops it is the file of the secret with that key, which the CLI
# finds in `TOH_CLI_SOPS`, and in the secret store the field of that name in
# the folder of the cluster or of a machine, which `TOH_CLI_SECRET_STORE`
# names. The secret store speaks the API of Vault, whatever implements it, so
# the CLI talks to it with bao, the free client of that API.
#
# NOTE: Nushell keeps no state across the commands of a run, so what a run
# collects (its log file, the secrets it handed out and the plan of a dry run)
# lives in the environment, which `def --env` carries back to the caller; the
# programs the CLI runs never see it
#
# Every command of the core that reaches outside of the CLI, to a program, a
# secret or a mount, is named `external <command>` and takes the id of its call
# site first, a fixed string like "status-systemd" that no data makes, and the
# subject of the call, like the machine it is about, in `--subject`. Both go
# into the log, and `dev preview` picks its fake answer by them: it swaps
# `system.nu`, through which all of them reach the system, for fake data, and
# `dev check` checks that it has an answer for every id.

use system.nu

# NOTE: the message of the error that stops the CLI, by which every catch
# finds it again, also inside the error of a closure that wraps it; a const
# comes before its first use in Nushell
const stopped = "Stopped by Ctrl+C"

# NOTE: the description of the background job that draws the spinner, by
# which the CLI finds it, and how it looks: the frames of the dots of gum, one
# every tick
const spinner_job = "toh-cli-spinner"
const spinner_frames = ["⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏"]
const spinner_tick = 100ms

# Runs the body of a command as one action and prints its result in the output
# mode, or in a dry run the changes it would make. When the body fails, it says
# what went wrong and where the whole log is, and exits with 1.
export def action [
  body: closure # What the command does, which returns its result
] {
  open-log
  remember ...(tokens | values)
  start-spinner
  # NOTE: after Ctrl+C stopped a program, the first catch around it is stopped
  # too, before its body runs, so the outer catch takes what the inner one
  # could not
  try {
    try {
      refuse-root
      do --env $body | ignore
      stop-spinner
      remove-files
    } catch { |error|
      exit-on-interrupt $error
      fail $error
    }
  } catch { |error|
    exit-on-interrupt $error
    fail $error
  }
}

# Raises the error that ends the CLI when the person pressed Ctrl+C, which
# every catch of the CLI raises again, up to the one of `toh-cli action`, which
# exits. Every catch of the CLI starts with it, which `dev check` checks,
# because Nushell raises Ctrl+C as an error that a catch would take for a
# failure of what it tried, and go on.
#
# NOTE: after Ctrl+C stopped a program, the first catch around it is stopped
# too, before its body runs, so the error reaches the catch around that one;
# and Nushell cannot exit inside a closure of each, where a catch may be
export def stop-on-interrupt [
  error: record # The error a catch got
] {
  if (interrupted $error) {
    error make { msg: $stopped }
  }
}

def interrupted [error: record]: nothing -> bool {
  let debug = $error.debug? | default ""
  ($debug | str contains "Interrupted {") or ($debug | str contains $stopped)
}

def fail [error: record] {
  stop-spinner
  remove-files
  report $error
  exit 1
}

# The catch of `toh-cli action`, which no other catch is around, so it exits
def exit-on-interrupt [error: record] {
  if (interrupted $error) {
    stop-spinner
    remove-files
    print -e $stopped
    exit 130
  }
}

# Makes one change, which a dry run only shows, as the output `dry-run`. A
# destructive change goes on in the terminal only once the person typed the
# name of what it overwrites, so that they know which thing they lose, and
# without a terminal it needs yes or dry run. An output that says what the
# change did goes in its closure, so that a dry run does not show it.
export def --env change [
  what: string # The change, like "Deleting the user alice"
  make: closure # What makes it, which returns what the command needs of it
  --destructive: string # What it overwrites, when it cannot be undone
] {
  let mode = mode
  if $mode.changes == "dry-run" {
    log --quiet $"Dry run, skipped: ($what)"
    output "dry-run" { change: $what, destructive: ($destructive != null) }
    return null
  }

  if $destructive != null and $mode.changes == "ask" {
    confirm $what $destructive
  }

  log $"($what)..."
  let result = do --env $make
  log --quiet $"($what): done"
  $result
}

# Shows one thing a command found, like the state of one machine, as soon as it
# has it. In the text mode, the template of its tag makes Markdown of the
# record, which glow shows in the terminal; elsewhere, like in a pipe, the
# Markdown is shown as it is, or only the field `--pipe` names, like what a
# program the command passes through printed, so that a script gets it as the
# program printed it. The other output modes show the record with its
# tag and its subject: JSON one line each, YAML one document each and TOML one
# entry of `output` each, so that a script reads them as they come.
#
# The tag is a fixed string like the id of a call site, and its template is
# `<tag>.mustache` in TOH_CLI_TEMPLATES, which `dev check` checks is there;
# the templates use triple braces, which leave the values as they are.
export def output [
  tag: string # The tag of the output, like "status-machine"
  record: record # What it shows
  --subject: string # What it is about, like a machine
  --pipe: string # A field a pipe gets as it is, like what a program printed
] {
  ({ tag: $tag }
    | merge (call-fields $tag $subject | reject call)
    | insert record $record
    | show-tagged --pipe $pipe)
}

# Runs a program, logs everything it prints and returns its stdout. When it
# fails, the terminal shows the last lines it printed, and after the last
# attempt the error says what failed. Secrets reach the program through
# `--environment` or `--stdin` and never through its arguments, which it checks.
# The settings say how many times to try (`attempts`), how many seconds apart
# (`delay`) and how many seconds each try may take (`timeout`, none when null).
# With `--complete`, it fails never and returns what the program printed and
# its exit code, like `complete`, for a caller that tells its failures apart.
export def "external execute" [
  id: string # The id of the call site, like "database-names"
  what: string # What the program does, like "Listing the users"
  command: list<string> # The program and its arguments
  --subject: string # What the call is about, like a machine
  --environment: record = {} # More environment for the program, like a token
  --stdin: string = "" # What the program reads
  --secret # Whether its stdout is a secret, which the log leaves out
  --settings: record = {} # The attempts, delay and timeout
  --complete # Return the record of `complete` instead of failing
] {
  if ($command | is-empty) {
    error make { msg: $"($what): there is no program to run" }
  }
  let program = $command | first
  refuse-secret-arguments $what $command
  let settings = { attempts: 1, delay: 0, timeout: null } | merge $settings
  let call = call-fields $id $subject

  log --fields $call $"($what)..."
  for attempt in 1..$settings.attempts {
    let output = (execute-once $id $subject $command $environment $stdin
      $settings.timeout)
    log-output $call $program $output $secret

    if $complete {
      log --quiet --fields $call $"($what): done"
      return $output
    }

    if $output.exit_code == 0 {
      log --quiet --fields $call $"($what): done"
      return $output.stdout
    }

    let failure = describe-failure $program $output.exit_code $settings.timeout
    if $attempt == $settings.attempts {
      show-tail $program $output $secret
      let attempts = if $settings.attempts > 1 {
        $" after ($settings.attempts) attempts"
      } else {
        ""
      }
      error make { msg: $"($what) failed: ($failure)($attempts)" }
    }

    log --fields $call (
      $"($what): ($failure), trying again"
      + $" in ($settings.delay) seconds"
    )
    sleep ($settings.delay | into duration --unit sec)
  }
}

# Runs a program that talks with the person, like a shell or a session of
# usql, with the terminal handed over to it, so that nothing it prints is
# captured or logged. Secrets reach it through `--environment` or a private
# file, which `toh-cli action` removes after it ends, and never through its
# arguments. Without a terminal, it fails and says to pass a command instead.
export def --env "external interact" [
  id: string # The id of the call site, like "shell-session"
  what: string # What the program does, like "Opening a shell on node1"
  command: list<string> # The program and its arguments
  --subject: string # What the call is about, like a machine
  --environment: record = {} # More environment for the program
] {
  refuse-secret-arguments $what $command
  if not (interactive) {
    error make {
      msg: $"($what) needs a terminal; without one, pass it a command to run"
    }
  }
  let program = $command | first
  let call = call-fields $id $subject

  log --fields $call $"($what)..."
  let exit_code = above-spinner {
    hide-state
    with-env $environment {
      system execute-attached $id $subject $command
    }
  }

  if $exit_code != 0 {
    error make { msg: $"($what) failed: ($program) exited with ($exit_code)" }
  }
  log --quiet --fields $call $"($what): done"
  null
}

# Runs a program on a machine of the cluster through ssh, as the user of the
# cluster, with the key and the known hosts that user has in ~/.ssh, and
# returns its stdout, like `toh-cli external execute` does for a program here.
# Its subject is the machine, unless it says another.
export def "external remote" [
  id: string # The id of the call site, like "status-systemd"
  what: string # What the program does, like "Asking systemd on node1"
  machine: record # The machine, with its name, address and user
  port: int # The port of the shell of the cluster
  command: list<string> # The program and its arguments, on the machine
  --subject: string # What the call is about, the machine by default
  --stdin: string = "" # What the program reads
  --secret # Whether its stdout is a secret, which the log leaves out
  --settings: record = {} # The attempts, delay and timeout
  --options: list<string> = [] # More options of ssh, like ConnectTimeout=5
] {
  (external execute $id $what
    (ssh-command $machine $port $command --options $options)
    --subject ($subject | default $machine.name)
    --stdin $stdin --secret=$secret --settings $settings)
}

# The command of ssh that runs a program on a machine of the cluster, which
# `toh-cli external remote` runs.
#
# NOTE: ssh joins the program and its arguments into one line for the shell of
# the machine, so each of them is quoted for that shell, to arrive as it was
# given
export def ssh-command [
  machine: record # The machine, with its address and user
  port: int # The port of the shell of the cluster
  command: list<string> # The program and its arguments, on the machine
  --options: list<string> = [] # More options of ssh, like ConnectTimeout=5
]: nothing -> list<string> {
  let line = $command
    | each { |argument| $argument | shell-quote }
    | str join " "
  let extra = $options | each { |option| [-o $option] } | flatten
  [ssh ...(ssh-options $port) ...$extra (ssh-login $machine) "--" $line]
}

# The options of ssh, or of scp with `--copy`, that every command that reaches
# a machine of the cluster passes: the port of the shell, and BatchMode, so that
# it fails instead of asking for a password or about a host it does not know,
# which the CLI cannot answer.
export def ssh-options [
  port: int # The port of the shell of the cluster
  --copy # For scp, which takes the port with another flag
]: nothing -> list<string> {
  let flag = if $copy { "-P" } else { "-p" }
  [$flag ($port | into string) -o BatchMode=yes]
}

# Where ssh and scp log in on a machine of the cluster, like `toh@10.0.0.1`.
export def ssh-login [
  machine: record # The machine, with its address and user
]: nothing -> string {
  $"($machine.user)@($machine.address)"
}

# Reads a secret, the one way the CLI gets its secrets, and remembers it, so
# that the log redacts it from then on. Its subject is its key.
export def --env "external secret" [
  id: string # The id of the call site, like "kv-password"
  key: string # Its key in cryl, like "valkey-admin-pass"
  --machine: string # Its machine, when it is no secret of the cluster
] {
  let value = match (secret-source) {
    "sops" => (system read-file $id $key (sops-path $key $machine))
    _ => (store-secret $id $key $machine)
  }
  remember $value
  $value
}

# A secret the person keeps in a file, like the master age key, which it reads
# and remembers, so that the log redacts it. Its subject is the path.
export def --env "external read-secret" [
  id: string # The id of the call site, like "publish-master-key"
  path: string # The path of the file
] {
  let value = system read-file $id $path $path
  remember $value
  $value
}

# A file that holds a secret, for a program that reads it only from a file,
# like a key of TLS. From sops, it is the file sops installed; from the secret
# store, a file only the user can read in `XDG_RUNTIME_DIR`, which
# `toh-cli action` removes when the command ends. Its subject is its key.
export def --env "external secret-file" [
  id: string # The id of the call site, like "kv-authority"
  key: string # Its key in cryl, like "valkey-admin-private"
  --machine: string # Its machine, when it is no secret of the cluster
] {
  if (secret-source) == "sops" {
    let path = sops-path $key $machine
    remember (system read-file $id $key $path)
    return $path
  }

  private-file $key (external secret $id $key --machine $machine)
}

# A file only the user can read, in `XDG_RUNTIME_DIR`, for a program that takes
# its settings only from a file. `toh-cli action` removes it when the command
# ends.
export def private-file [
  name: string # Its name, like "himalaya.toml"
  content: string # What it holds
] {
  let directory = files-directory
  mkdir $directory
  ^chmod 700 $directory
  let path = $directory | path join $name
  touch $path
  ^chmod 600 $path
  $content | save --force $path
  $path
}

# A folder only the user can read, in `XDG_RUNTIME_DIR`, for what a command
# writes on the way, like the dumps of a backup. `toh-cli action` removes it
# when the command ends.
export def private-directory [
  name: string # Its name, like "backup-database"
] {
  let parent = files-directory
  mkdir $parent
  ^chmod 700 $parent
  let path = $parent | path join $name
  mkdir $path
  ^chmod 700 $path
  $path
}

# The id of a new backup, the time it began, which groups the snapshots of
# every capability it backs up. A backup is one or more snapshots of the restic
# repository of the backups, each tagged with its capability and its backup.
export def backup-id []: nothing -> string {
  date now | date to-timezone UTC | format date "%Y-%m-%dT%H-%M-%SZ"
}

# Backs up what a program prints as one file of a backup of a capability, like
# the dump of a database, which goes straight into restic and nowhere else on
# the way, and returns the id of its snapshot. Its subject is the name.
export def --env "external backup-stream" [
  id: string # The id of the call site, like "database-backup-dump"
  capability: string # The capability, like "database"
  backup: string # The id of the backup
  name: string # The name of the file in the backup, like "kept.dump"
  command: list<string> # The program that prints it and its arguments
  --environment: record = {} # More environment for the program
]: nothing -> string {
  (restic-backup $id $name $"Backing up ($name) of ($capability)" $capability
    $backup [--stdin-from-command --stdin-filename $name "--" ...$command]
    $environment)
}

# Backs up a folder as a backup of a capability, like a mount of its files,
# and returns the id of its snapshot.
#
# NOTE: a mount gives its files other inode numbers each time, and restic would
# read every file again for that, instead of only those that changed
export def --env "external backup-directory" [
  id: string # The id of the call site, like "s3-backup-buckets"
  capability: string # The capability, like "s3"
  backup: string # The id of the backup
  directory: string # The folder, the same each time, see `mount-directory`
]: nothing -> string {
  (restic-backup $id $capability $"Backing up ($capability)" $capability
    $backup [--ignore-inode $directory] {})
}

# The snapshots of one backup of a capability, of the latest by default, each
# with its id, its time, the paths it backed up, its capability and its backup.
# Its subject is the capability.
export def --env "external backup-snapshots" [
  id: string # The id of the call site, like "database-restore-snapshots"
  capability: string # The capability, like "database"
  backup: string = "latest" # The id of the backup, the latest by default
]: nothing -> list<record> {
  let snapshots = restic-snapshots $id $capability
  if ($snapshots | is-empty) {
    error make { msg: $"There is no backup of ($capability)" }
  }

  let picked = if $backup == "latest" {
    $snapshots | last | get backup
  } else {
    $backup
  }
  let found = $snapshots | where backup == $picked
  if ($found | is-empty) {
    error make { msg: $"There is no backup ($backup) of ($capability)" }
  }
  $found
}

# The backups in the repository, the newest last, each with its time and the
# capabilities it holds.
export def --env "external backups" [
  id: string # The id of the call site, like "backup-list"
]: nothing -> list<record> {
  let snapshots = restic-snapshots $id
  $snapshots
    | get backup
    | uniq
    | each {|backup|
        let parts = $snapshots | where backup == $backup
        {
          backup: $backup
          time: ($parts | first | get time)
          capabilities: ($parts | get capability | uniq)
        }
      }
}

# Reads every file of a snapshot again, so that a backup that does not open
# fails right away instead of on the day it is needed.
export def --env "external read-backup" [
  id: string # The id of the call site, like "s3-backup-read"
  what: string # What it reads, like "the buckets"
  snapshot: string # The id of the snapshot
] {
  (external execute $id $"Reading ($what) of the backup again"
    [restic dump --archive tar --target /dev/null $snapshot "/"]
    --environment (restic-environment))
    | ignore
}

# Streams one file of a snapshot into a program, like a dump into pg_restore,
# and fails when either fails.
export def --env "external restore-stream" [
  id: string # The id of the call site, like "database-restore-dump"
  what: string # What it restores, like "Restoring kept"
  snapshot: string # The id of the snapshot
  path: string # The file in the snapshot, like "/kept.dump"
  command: list<string> # The program that reads it and its arguments
  --subject: string # What the call is about, like a database
  --environment: record = {} # More environment for the program
] {
  (external pipe $id $what [restic dump $snapshot $path] $command
    --subject $subject
    --environment (restic-environment | merge $environment))
    | ignore
}

# Restores a folder of a snapshot into a folder, and deletes there what the
# snapshot does not hold, apart from what it excludes.
#
# NOTE: restic deletes in a target only with an include or an exclude, against
# a mistake that empties a whole system, so it takes at least one
export def --env "external restore-directory" [
  id: string # The id of the call site, like "filesystem-restore"
  what: string # What it restores, like "Restoring the files"
  snapshot: string # The id of the snapshot
  source: string # The folder in the snapshot
  target: string # The folder it restores into
  exclude: list<string> # What it leaves alone, relative to the source
] {
  if ($exclude | is-empty) {
    error make { msg: $"($what): restic deletes only with an exclude" }
  }
  let excludes = $exclude | each {|pattern| [--exclude $pattern] } | flatten
  (external execute $id $what
    [restic restore $"($snapshot):($source)" --target $target --delete --verify
      ...$excludes]
    --environment (restic-environment))
    | ignore
}

# What a snapshot of a folder holds, the files and the folders in it, each with
# its path in the snapshot, its path inside the folder it backed up, and its
# type, `file` or `dir`.
export def --env "external backup-files" [
  id: string # The id of the call site, like "s3-restore-files"
  snapshot: record # The snapshot, as `backup-snapshots` lists it
]: nothing -> list<record> {
  let prefix = ($snapshot.paths | first) + "/"
  (
    external execute $id "Listing what the backup holds"
      [restic ls --json $snapshot.id]
      --environment (restic-environment)
  )
    | lines
    | each {|line| $line | from json }
    | where {|node| $node.struct_type? == "node" and ($node.path starts-with $prefix) }
    | each {|node|
        {
          path: $node.path
          inside: ($node.path | str substring ($prefix | str length)..)
          type: $node.type
        }
      }
}

# A folder to mount on, only the user can reach, which is the same in every
# run, so that restic sees the same paths each time and reads only what
# changed. It fails when something is mounted there already, like a mount of
# another backup that runs. Its subject is its name.
export def "external mount-directory" [
  id: string # The id of the call site, like "s3-backup-directory"
  name: string # Its name, like "s3"
]: nothing -> string {
  let parent = runtime-directory | path join "toh-mounts"
  let path = $parent | path join $name
  if (system mounted-at $id $name $path) {
    error make {
      msg: $"Something is mounted at ($path) already, like another backup"
    }
  }

  mkdir $path
  ^chmod 700 $parent $path
  $path
}

# Mounts with a program that serves a mount through FUSE in the foreground,
# like rclone mount, runs the body while it is there, and unmounts it again,
# also when the body fails.
export def --env "external mounted" [
  id: string # The id of the call site, like "s3-backup-mount"
  what: string # What it mounts, like "the buckets"
  command: list<string> # The program and its arguments
  directory: string # Where it mounts, see `mount-directory`
  body: closure # What runs while it is mounted, which returns the result
  --subject: string # What the call is about, like a filesystem
  --environment: record = {} # More environment for the program
] {
  refuse-secret-arguments $what $command
  let program = $command | first
  let settings = settings "mount" { timeout: 60 }
  let call = call-fields $id $subject
  let report = (
    private-directory "mounts" | path join $"($directory | path basename).json"
  )
  rm --force $report

  log --fields $call $"Mounting ($what)..."
  job spawn {
    (execute-once $id $subject $command $environment "" null
      | to json
      | save --force $report)
  }
    | ignore
  let deadline = (date now) + ($settings.timeout * 1sec)
  loop {
    if (system mounted-at $id $subject $directory) {
      break
    }
    if ($report | path exists) {
      let output = open $report
      log-output $call $program $output false
      error make {
        msg: $"Mounting ($what) failed: ($program) exited with ($output.exit_code)"
      }
    }
    if (date now) > $deadline {
      try {
        unmount $directory $report $settings.timeout
      } catch {|error|
        stop-on-interrupt $error
      }
      error make {
        msg: $"Mounting ($what) failed: it took more than ($settings.timeout) seconds"
      }
    }
    sleep 200ms
  }
  log --quiet --fields $call $"Mounting ($what): done"

  let outcome = try {
    { result: (do --env $body) }
  } catch {|error|
    stop-on-interrupt $error
    { error: ($error.msg? | default "something went wrong") }
  }
  unmount $directory $report $settings.timeout
  if "error" in $outcome {
    error make { msg: $outcome.error }
  }
  $outcome.result
}

# Runs one program into another, like a dump into pg_restore, and returns what
# the second printed. It fails when either fails, also when the first fails
# half way, after the second read part of what it printed.
#
# NOTE: through bash, for its pipefail, which Nushell lacks; the programs and
# their arguments reach it as arguments of its own, never as its code
export def "external pipe" [
  id: string # The id of the call site, like "database-restore-dump"
  what: string # What they do, like "Restoring kept"
  from: list<string> # The program that prints and its arguments
  to: list<string> # The program that reads and its arguments
  --subject: string # What the call is about, like a database
  --environment: record = {} # More environment for both
] {
  let script = 'set -o pipefail; count=$1; shift; "${@:1:count}" | "${@:count+1}"'
  (external execute $id $what
    [bash -c $script bash ($from | length | into string) ...$from ...$to]
    --subject $subject
    --environment $environment)
}

# Runs another command of the CLI as a step of this one, like `toh backup` runs
# the backup of each capability, and returns its result. The step makes its
# changes without asking, because this command asked already, and it gets the
# tokens of the secret store, which no other program does.
export def --env "external step" [
  id: string # The id of the call site, like "backup-capability"
  what: string # What it does, like "Backing up database"
  script: string # The script of the CLI
  arguments: list<string> # The command and its arguments, like [backup s3]
  --subject: string # What the call is about, like a capability
] {
  let environment = {
    TOH_CLI_OUTPUT: "json"
    TOH_CLI_INTERACTION: "script"
    TOH_CLI_CHANGES: "yes"
  }
  (external execute $id $what [$script ...$arguments]
    --subject $subject
    --environment ($environment | merge (tokens)))
    | lines
    | where {|line| $line != "" }
    | each {|line|
        let tagged = $line | from json
        $tagged | show-tagged
        $tagged
      }
}

# Makes the restic repository of the backups, which needs its password.
export def --env "external backup-init" [
  id: string # The id of the call site, like "backup-init"
] {
  let environment = restic-environment
  (external execute $id
    $"Making the repository ($environment.RESTIC_REPOSITORY)"
    [restic init] --environment $environment)
    | ignore
  $environment.RESTIC_REPOSITORY
}

# One of the options, either the value the person gave as an argument, the only
# option there is, or picked through gum.
export def pick [
  what: string # What to pick, like "machine"
  options: list<string> # What there is to pick from
  --value: string # What the person gave as an argument
] {
  if $value != null {
    if $value in $options {
      return $value
    }
    error make {
      msg: (
        $"There is no ($what) ($value); there is"
        + $" ($options | str join ', ')"
      )
    }
  }

  if ($options | is-empty) {
    error make { msg: $"There is no ($what) to pick" }
  }
  if ($options | length) == 1 {
    return ($options | first)
  }
  refuse-no-terminal $"the ($what)" "as an argument"
  above-spinner { ^gum choose --header $"Pick the ($what):" ...$options }
    | str trim
}

# Text, either what the person gave as an argument or typed into gum.
export def ask [
  what: string # What to ask for, like "the name of the user"
  --value: string # What the person gave as an argument
] {
  if $value != null {
    return $value
  }

  refuse-no-terminal $what "as an argument"
  above-spinner { ^gum input --placeholder $what } | str trim
}

# A secret the person gives, from an environment variable or typed into gum
# without showing it, and never as an argument, which every process of the
# machine can read. It is remembered, so that the log redacts it.
export def --env ask-secret [
  what: string # What to ask for, like "the password of alice"
  variable: string # The environment variable a script passes it in
] {
  let given = $env | get -o $variable
  let value = if $given != null {
    $given
  } else {
    refuse-no-terminal $what $"in the environment variable ($variable)"
    above-spinner { ^gum input --password --placeholder $what }
      | str replace --regex '\n$' ''
  }
  remember $value
  $value
}

# Writes one line to the log file of the run in logfmt, and tells the person in
# the terminal, where a step that is info shows in the spinner until the next
# one; in script mode the line goes to stderr instead. Every secret the run
# handed out is redacted from both.
export def log [
  message: string # What happened, for the person
  --quiet # Only for the log, not for the person in the terminal
  --level: string = "info" # How bad it is, `info` or `error`
  --fields: record = {} # More about it, like the program that printed it
] {
  let fields = (
    {
      time: (date now | format date "%Y-%m-%dT%H:%M:%S%.3f%:z")
      level: $level
      msg: $message
    }
      | merge $fields
      | items { |name, value| { name: $name, value: ($value | redact) } }
      | reduce --fold {} { |field, fields|
          $fields | insert $field.name $field.value
        }
  )
  let line = logfmt $fields

  if (script) {
    print -e $line
  } else if not $quiet {
    let text = $message | redact
    let spun = $level == "info" and (spinner-step $text)
    if not $spun {
      above-spinner { print -e $text }
    }
  }

  let file = $env.TOH_CLI_LOG?
  if $file != null {
    $"($line)\n" | save --append $file
  }
}

# The modes of the run, from their environment variables, which fail when they
# hold a value that is no mode.
export def mode [] {
  {
    output: (choose TOH_CLI_OUTPUT [text json yaml toml])
    changes: (choose TOH_CLI_CHANGES [ask yes dry-run])
    interaction: (choose TOH_CLI_INTERACTION [terminal script])
  }
}

# Runs the script again with one mode set, for the commands that enter a mode,
# like `toh json`. It fails when the mode is set to something else already,
# because yes and dry run, for example, make no sense together.
export def rerun [
  script: string # The script to run again
  variable: string # The variable of the mode, like TOH_CLI_OUTPUT
  value: string # The value of the mode, like json
  ...arguments: string # The rest of the command line
] {
  let current = $env | get -o $variable
  if $current != null and $current != $value {
    error make {
      msg: $"($variable) is ($current) already, so it cannot be ($value) too"
    }
  }

  with-env { ($variable): $value } {
    exec $script ...$arguments
  }
}

# The settings of an action, like its retries and timeouts. Each one is the
# environment variable `TOH_CLI_<ACTION>_<SETTING>` when it is set, else
# `TOH_CLI_<SETTING>`, else its default.
export def settings [
  action: string # The action, like "backup"
  defaults: record # The settings and their defaults
] {
  let prefix = (
    $action | str uppercase | str replace --all --regex '[^A-Z0-9]+' '_'
  )
  $defaults
    | items { |name, fallback|
        let suffix = $name | str uppercase
        let given = (
          $env
            | get -o $"TOH_CLI_($prefix)_($suffix)"
            | default ($env | get -o $"TOH_CLI_($suffix)")
        )
        let value = if $given == null {
          $fallback
        } else if ($fallback | describe) == "int" {
          $given | into int
        } else {
          $given
        }
        { name: $name, value: $value }
      }
    | reduce --fold {} { |setting, settings|
        $settings | insert $setting.name $setting.value
      }
}

# The text with every secret the run handed out replaced by one fixed string,
# which gives away nothing about it, not even its length.
export def redact []: any -> string {
  let text = $in | stringify
  secrets
    | sort-by --reverse { |secret| $secret | str length }
    | reduce --fold $text { |secret, text|
        $text | str replace --all $secret "[redacted]"
      }
}

# One line of logfmt, with the values quoted where they need it.
export def logfmt [fields: record]: nothing -> string {
  $fields
    | items { |name, value| $"($name)=($value | stringify | quote)" }
    | str join " "
}

# The environment of bao: the address of the secret store and the token, when
# one is in the environment of the CLI, which no other program gets.
export def secret-store-environment []: nothing -> record {
  { BAO_ADDR: (secret-store-address) } | merge (tokens)
}

# The address of the secret store, the proxy of the secrets capability, for
# the commands that talk to it, like `toh login`.
export def secret-store-address []: nothing -> string {
  let address = secret-store | get -o address
  if $address == null {
    error make { msg: "The cluster has no secret store to talk to" }
  }
  $address
}

# Where the secret store keeps the secrets of the cluster: its mount, and the
# folders of the cluster and of the machines.
export def secret-store []: nothing -> record {
  $env.TOH_CLI_SECRET_STORE? | default "{}" | from json
}

# NOTE: in script mode the log line on stderr says what failed already
def report [error: record] {
  let message = $error.msg? | default "something went wrong"
  log --quiet=(not (script)) --level error $"Failed: ($message)"
  $error.rendered?
    | default ""
    | ansi strip
    | lines
    | each { |line| log --quiet --level error $line }
    | ignore

  if not (script) {
    show-problem "failed" { message: $message, log: $env.TOH_CLI_LOG? }
  }
}

def --env open-log [] {
  if (script) or $env.TOH_CLI_LOG? != null {
    return
  }

  let directory = (
    $env.XDG_STATE_HOME?
      | default ($env.HOME | path join .local state)
      | path join toh
  )
  mkdir $directory
  ^chmod 700 $directory

  let name = $"(date now | format date '%Y-%m-%dT%H-%M-%S')-($nu.pid).log"
  let file = $directory | path join $name
  touch $file
  ^chmod 600 $file
  $env.TOH_CLI_LOG = $file
}

# NOTE: the tests run as root, so they allow it with TOH_CLI_ROOT, which
# nothing else sets
def refuse-root [] {
  if (is-admin) and ($env.TOH_CLI_ROOT? | default "false") != "true" {
    error make { msg: "The CLI does not run as root, run it as your own user" }
  }
}

def secret-source [] {
  choose TOH_CLI_SECRET_SOURCE [store sops]
}

def sops-path [key: string, machine: any] {
  let this = sys host | get hostname
  if $machine != null and $machine != $this {
    error make {
      msg: (
        $"The secrets of ($machine) are not in sops on ($this), which has only"
        + " its own"
      )
    }
  }

  let path = $env.TOH_CLI_SOPS? | default "{}" | from json | get -o $key
  if $path == null {
    error make { msg: $"Sops installed no ($key) on ($this)" }
  }
  $path
}

def store-secret [id: string, key: string, machine: any] {
  let store = secret-store
  let path = if $machine == null {
    $store.cluster
  } else {
    $"($store.machines)/($machine)"
  }

  let output = (
    external execute $id $"Reading ($key) of ($path) from the secret store"
      [bao kv get $"-mount=($store.mount)" "-format=json" $path]
      --subject $key
      --environment (secret-store-environment)
      --secret
  )
  # NOTE: the error of a parse shows the text it could not parse, which is
  # the secret, so it gets an error of its own
  let read = try {
    $output | from json
  } catch {|error|
    stop-on-interrupt $error
    error make { msg: $"The secret store answered with no JSON for ($path)" }
  }

  let value = $read | get -o data.data | default {} | get -o $key
  if $value == null {
    error make { msg: $"The secret store has no ($key) at ($path)" }
  }
  $value | into string
}

# NOTE: named after the process and not kept in the environment, because the
# catch of `toh-cli action` does not see what its try changed there
def files-directory [] {
  runtime-directory | path join $"toh-($nu.pid)"
}

def runtime-directory []: nothing -> string {
  let runtime = $env.XDG_RUNTIME_DIR?
  if $runtime == null {
    error make {
      msg: "XDG_RUNTIME_DIR is not set, so there is no private place for files"
    }
  }
  $runtime
}

# NOTE: the program stops serving once its mount is gone, which writes its
# report; a user that is not root unmounts through the fusermount3 of the
# system, which may unmount what the user mounted, and root does not need it
def unmount [directory: string, report: string, timeout: int] {
  let command = if (is-admin) {
    [umount $directory]
  } else {
    [fusermount3 -u $directory]
  }
  (external execute "toh-cli-unmount" $"Unmounting ($directory)" $command
    --subject ($directory | path basename))
    | ignore
  let deadline = (date now) + ($timeout * 1sec)
  while not ($report | path exists) and (date now) < $deadline {
    sleep 200ms
  }
  rm --force $report
  ^rmdir $directory
}

# The repository of the backups and its password, for restic: the repository
# is TOH_CLI_BACKUP_REPOSITORY when it is set, which the `--repository` of the
# commands sets, else the one of the cluster
def --env restic-environment [] {
  let backup = $env.TOH_CLI_BACKUP? | default "{}" | from json
  let repository = $env.TOH_CLI_BACKUP_REPOSITORY? | default $backup.repository?
  if $repository == null {
    error make {
      msg: (
        "There is no repository for the backups: pass --repository or set"
        + " TOH_CLI_BACKUP_REPOSITORY"
      )
    }
  }
  if $backup.password? == null {
    error make { msg: "The cluster has no password for its backups" }
  }
  let password = external secret "toh-cli-backup-password" $backup.password
  { RESTIC_REPOSITORY: $repository, RESTIC_PASSWORD: $password }
}

# The snapshots of the backups, the oldest first, of one capability or of all
def --env restic-snapshots [
  id: string
  capability?: string
]: nothing -> list<record> {
  let filter = if $capability == null {
    []
  } else {
    [--tag (backup-tag capability $capability)]
  }
  (
    external execute $id "Listing the backups"
      [restic snapshots --json ...$filter]
      --subject $capability
      --environment (restic-environment)
  )
    | from json
    | default []
    | each {|snapshot|
        let tags = $snapshot.tags? | default []
        {
          id: $snapshot.id
          time: $snapshot.time
          paths: $snapshot.paths
          capability: (backup-tag-value $tags capability)
          backup: (backup-tag-value $tags backup)
        }
      }
    | where {|snapshot| $snapshot.capability != null and $snapshot.backup != null }
}

def --env restic-backup [
  id: string
  subject: string
  what: string
  capability: string
  backup: string
  arguments: list<string>
  environment: record
]: nothing -> string {
  (
    external execute $id $what
      [restic backup --json --quiet
        --tag (backup-tag capability $capability)
        --tag (backup-tag backup $backup)
        ...$arguments]
      --subject $subject
      --environment (restic-environment | merge $environment)
  )
    | lines
    | each {|line| $line | from json }
    | where message_type == "summary"
    | last
    | get snapshot_id
}

def backup-tag [name: string, value: string]: nothing -> string {
  $"toh-($name)=($value)"
}

def backup-tag-value [tags: list<string>, name: string] {
  let prefix = $"toh-($name)="
  $tags
    | where {|tag| $tag starts-with $prefix }
    | each {|tag| $tag | str substring ($prefix | str length).. }
    | get -o 0
}

def remove-files [] {
  if $env.XDG_RUNTIME_DIR? != null {
    rm --recursive --force (files-directory)
  }
}

def refuse-no-terminal [what: string, where: string] {
  if not (interactive) {
    error make { msg: $"Missing ($what): pass it ($where)" }
  }
}

def refuse-secret-arguments [what: string, command: list<string>] {
  let secrets = secrets
  let leaks = $command | any { |argument|
    $secrets | any { |secret| $argument | str contains $secret }
  }
  if $leaks {
    error make {
      msg: (
        $"($what): a secret would go on the command line of"
        + $" ($command | first), where every process of the machine can read"
        + " it; pass it through --environment or --stdin"
      )
    }
  }
}

def confirm [what: string, name: string] {
  if not (interactive) {
    error make {
      msg: (
        $"($what) cannot be undone and there is nobody to ask, so it needs yes"
        + " or dry run"
      )
    }
  }

  let header = (
    $"($what) cannot be undone. To go on, type ($name), the name of what it"
    + " overwrites:"
  )
  let typed = try {
    above-spinner { ^gum input --header $header --placeholder $name }
      | str trim
  } catch {|error|
    stop-on-interrupt $error
    ""
  }
  if $typed != $name {
    error make { msg: $"($what): cancelled, since ($name) was not typed" }
  }
}

def execute-once [
  id: string
  subject: any
  command: list<string>
  environment: record
  stdin: string
  timeout: any
] {
  let command = if $timeout == null {
    $command
  } else {
    ["timeout" $"($timeout)s"] ++ $command
  }

  do {
    hide-state
    with-env $environment {
      system execute $id $subject $command $stdin
    }
  }
}

# NOTE: the tokens of the secret store and the state of the run reach only the
# programs that get them through their environment
def --env hide-state [] {
  hide-env -i TOH_CLI_SECRETS TOH_CLI_LOG BAO_TOKEN VAULT_TOKEN
}

def log-output [
  call: record
  program: string
  output: record
  secret: bool
] {
  let stdout = if $secret { [] } else { $output.stdout | lines }
  let fields = $call | merge { program: $program }
  for line in $stdout {
    log --quiet --fields ($fields | insert stream stdout) $line
  }
  for line in ($output.stderr | lines) {
    log --quiet --fields ($fields | insert stream stderr) $line
  }
}

# The fields of the log of a call site, its id and its subject when it has one
def call-fields [id: string, subject: any]: nothing -> record {
  if $subject == null {
    { call: $id }
  } else {
    { call: $id, subject: $subject }
  }
}

# NOTE: in script mode every line is on stderr already
def show-tail [program: string, output: record, secret: bool] {
  if (script) {
    return
  }

  let printed = if ($output.stderr | is-empty) and not $secret {
    $output.stdout
  } else {
    $output.stderr
  }
  let length = $env.TOH_CLI_TAIL? | default 20 | into int
  let tail = $printed | lines | last $length
  if ($tail | is-empty) {
    return
  }

  (show-problem "failed-program"
    { program: $program, lines: ($tail | str join "\n" | redact) })
}

# Shows on stderr what went wrong, like an output: the template of its tag
# makes Markdown of the record, which glow shows when stderr is a terminal, and
# which goes as it is to stderr otherwise
#
# NOTE: glow styles only what it writes to a terminal, so its stdout is the
# terminal of stderr
def show-problem [tag: string, record: record] {
  let markdown = markdown $tag $record
  above-spinner {
    if (is-terminal --stderr) {
      $markdown | ^glow - o> /dev/stderr
    } else {
      print -e $"($markdown)\n"
    }
  }
}

# NOTE: `timeout` exits with 124 when the program took too long
def describe-failure [program: string, exit_code: int, timeout: any] {
  if $timeout != null and $exit_code == 124 {
    $"($program) took longer than ($timeout) seconds"
  } else {
    $"($program) exited with ($exit_code)"
  }
}

def --env remember [...values: string] {
  $env.TOH_CLI_SECRETS = (secrets | append $values | uniq)
}

def secrets [] {
  $env.TOH_CLI_SECRETS? | default [] | where { |secret| $secret != "" }
}

def tokens [] {
  [BAO_TOKEN VAULT_TOKEN]
    | where { |name| ($env | get -o $name) != null }
    | reduce --fold {} { |name, tokens|
        $tokens | insert $name ($env | get $name)
      }
}

def interactive [] {
  not (script) and (is-terminal --stdin) and (is-terminal --stderr)
}

def script [] {
  $env.TOH_CLI_INTERACTION? == "script"
}

def choose [variable: string, values: list<string>] {
  let value = $env | get -o $variable | default ($values | first)
  if $value not-in $values {
    error make {
      msg: (
        $"($variable) is ($value), but it can only be one of"
        + $" ($values | str join ', ')"
      )
    }
  }
  $value
}

# Shows an output with its tag and subject in the output mode, the one of
# `toh-cli output` or one of a command that `toh-cli external step` ran
def show-tagged [--pipe: string]: record -> nothing {
  let tagged = $in
  log --quiet --fields ($tagged | reject record) ($tagged.record | to json --raw)
  let output = (mode).output
  if $output == "text" {
    above-spinner { show-output $tagged.tag $tagged.record --pipe $pipe }
    return
  }

  let text = match $output {
    "json" => ($tagged | to json --raw)
    "yaml" => $"---\n($tagged | to yaml)"
    _ => ({ output: [$tagged] } | to toml)
  }
  above-spinner { print $text }
}

# NOTE: glow styles only what goes to a terminal, so it gets the terminal
# itself, as a program that is no last statement and whose output goes into no
# pipe; it takes its style from the settings of the person
def show-output [tag: string, record: record, --pipe: string] {
  if $pipe != null and not (is-terminal --stdout) {
    print -n ($record | get $pipe)
    return
  }
  let record = if $pipe == null {
    $record | humanize-times
  } else {
    $record | update $pipe {|shown| $shown | get $pipe | str trim --right }
  }

  let markdown = markdown $tag $record
  if (is-terminal --stdout) {
    $markdown | ^glow -
    null
  } else {
    print $"($markdown)\n"
  }
}

# NOTE: in a terminal, the steps of a command show one at a time in a spinner
# on the last line of stderr, which a background job draws, so that what the
# command shows stays above it; everything else that writes to the terminal
# hides it first, through `above-spinner`. A script, and a step that runs the
# CLI again, has no terminal on stderr and so no spinner.
def start-spinner [] {
  if not (spins) or (spinner) != null {
    return
  }
  job spawn --description $spinner_job { spin } | ignore
}

# Ends the spinner and waits for it, so that nothing it draws comes after what
# the CLI prints next, and clears its line
#
# NOTE: after Ctrl+C the spinner ends on its own, maybe before it could clear
# its line, so the line is cleared here too
def stop-spinner [] {
  if (tell-spinner { kind: stop }) {
    wait-for-spinner
  }
  if (spins) {
    print -e -n "\r\e[2K"
  }
}

def spins []: nothing -> bool {
  not (script) and (is-terminal --stderr)
}

# Runs what writes to the terminal, like gum or an output, with the spinner
# hidden, and returns what it returns
def above-spinner [body: closure] {
  if not (tell-spinner { kind: hide }) {
    return (do $body)
  }
  wait-for-spinner
  let result = do $body
  tell-spinner { kind: show } | ignore
  $result
}

# Shows a step in the spinner, and whether there is one to show it
def spinner-step [text: string]: nothing -> bool {
  tell-spinner { kind: step, text: $text }
}

# NOTE: the spinner may have ended on its own, after Ctrl+C, between the time
# the CLI found it and the time it tells it something
def tell-spinner [message: record]: nothing -> bool {
  let id = spinner
  if $id == null {
    return false
  }
  try {
    $message | job send $id
    true
  } catch {|error|
    stop-on-interrupt $error
    false
  }
}

# NOTE: the spinner answers on the mailbox of the main thread, whose id is 0
def wait-for-spinner [] {
  try {
    job recv --timeout 1sec | ignore
  } catch {|error|
    stop-on-interrupt $error
  }
}

def spinner []: nothing -> any {
  # NOTE: `job list` has a description column only while a job has one, so
  # with no job, or only jobs without one, there is no column to read
  job list | where description? == $spinner_job | get -o 0.id
}

# The loop of the background job of the spinner, which draws a frame every
# tick and takes the messages of the CLI in between; a step also shows it
# again, in case what hid it failed before it could
#
# NOTE: an error of a job is printed to the terminal, so this one raises none,
# and ends on Ctrl+C, which the main thread handles
def spin [] {
  mut text = ""
  mut shown = true
  loop {
    let message = try {
      job recv --timeout $spinner_tick
    } catch {|error|
      if (interrupted $error) {
        print -e -n "\r\e[2K"
        "stopped" | job send 0
        return
      }
      null
    }

    match $message.kind? {
      "step" => {
        $text = $message.text
        $shown = true
      }
      "show" => {
        $shown = true
      }
      "hide" => {
        print -e -n "\r\e[2K"
        $shown = false
        "hidden" | job send 0
      }
      "stop" => {
        print -e -n "\r\e[2K"
        "stopped" | job send 0
        return
      }
    }

    if $shown and $text != "" {
      print -e -n $"\r\e[2K(spinner-line $text)"
    }
  }
}

# NOTE: a line longer than the terminal wraps, and then the spinner clears only
# its last part, so it is cut to the width of the terminal
def spinner-line [text: string]: nothing -> string {
  let ticks = (date now | into int) // ($spinner_tick | into int)
  let frame = $spinner_frames | get ($ticks mod ($spinner_frames | length))
  let width = (term size).columns - 2
  let cut = if ($text | str length) > $width {
    $"($text | str substring 0..<($width - 1))…"
  } else {
    $text
  }
  $"(ansi magenta)($frame)(ansi reset) ($cut)"
}

# The Markdown the template of a tag makes of a record
def markdown [tag: string, record: record]: nothing -> string {
  let directory = $env.TOH_CLI_TEMPLATES? | default ""
  let template = $directory | path join $"($tag).mustache"
  if $directory == "" or not ($template | path exists) {
    error make { msg: $"There is no template for ($tag)" }
  }
  $record | to json | ^mustache $template | str trim
}

# Every time in a value as how long ago or from now it is, like "in 12 hours",
# for a person to read
#
# NOTE: a time that came from another run of the CLI, through JSON, or from a
# program is text, so text that is a whole time of RFC 3339 is one too
def humanize-times []: any -> any {
  let value = $in
  match ($value | describe --detailed | get type) {
    "datetime" => ($value | date humanize)
    "string" => {
      let time = (
        '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$'
      )
      if $value =~ $time {
        $value | into datetime | date humanize
      } else {
        $value
      }
    }
    "record" => {
      $value
        | columns
        | reduce --fold $value {|name, humanized|
            $humanized | update $name ($humanized | get $name | humanize-times)
          }
    }
    "list" => ($value | each {|item| $item | humanize-times })
    _ => $value
  }
}

def stringify []: any -> string {
  let value = $in
  if ($value | describe) == "string" {
    $value
  } else {
    $value | to json --raw
  }
}

def shell-quote []: string -> string {
  $"'($in | str replace --all "'" "'\\''")'"
}

def quote []: string -> string {
  let text = $in
  if $text != "" and not ($text =~ '[\s="\\]') {
    return $text
  }

  let escaped = (
    $text
      | str replace --all '\' '\\'
      | str replace --all '"' '\"'
      | str replace --all "\n" '\n'
      | str replace --all "\t" '\t'
  )
  $"\"($escaped)\""
}
