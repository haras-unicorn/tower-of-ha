# The core of the `toh` CLI, which its commands build on with `use toh-cli`. A
# command is one action, whose body runs through `toh-cli action`: it reads
# with `toh-cli execute` and `toh-cli secret`, changes with `toh-cli change`,
# which a dry run skips, and asks for what is missing with `toh-cli pick`,
# `toh-cli ask` and `toh-cli ask-secret`. `toh-cli action` then shows the
# result in the output mode, or what went wrong in a way a person can read.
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
# OpenBao, which is the default, and `TOH_CLI_ROOT` to `true`, so that it runs
# as root, which can read them. A secret is named by its key in cryl, like
# `valkey-admin-pass`, for both sources: in sops it is the file of the secret
# with that key, which the CLI finds in `TOH_CLI_SOPS`, and in OpenBao the
# field of that name in the folder of the cluster or of a machine, which
# `TOH_CLI_OPENBAO` names.
#
# NOTE: Nushell keeps no state across the commands of a run, so what a run
# collects (its log file, the secrets it handed out and the plan of a dry run)
# lives in the environment, which `def --env` carries back to the caller; the
# programs the CLI runs never see it

# Runs the body of a command as one action and prints its result in the output
# mode, or in a dry run the changes it would make. When the body fails, it says
# what went wrong and where the whole log is, and exits with 1.
export def action [
  body: closure # What the command does, which returns its result
] {
  open-log
  remember ...(tokens | values)
  try {
    refuse-root
    let result = do --env $body
    remove-files
    present $result
  } catch { |error|
    remove-files
    report $error
    exit 1
  }
}

# Makes one change, which a dry run only adds to its plan. A destructive change
# asks first in the terminal, and without a terminal it needs yes or dry run.
export def --env change [
  what: string # The change, like "Deleting the user alice"
  make: closure # What makes it, which returns what the command needs of it
  --destructive # Whether it cannot be undone
] {
  let mode = mode
  if $mode.changes == "dry-run" {
    $env.TOH_CLI_PLAN = (
      $env.TOH_CLI_PLAN?
        | default []
        | append { change: $what, destructive: $destructive }
    )
    log $"Dry run, skipped: ($what)"
    return null
  }

  if $destructive and $mode.changes == "ask" {
    confirm $what
  }

  log $"($what)..."
  let result = do --env $make
  log --quiet $"($what): done"
  $result
}

# Runs a program, logs everything it prints and returns its stdout. When it
# fails, the terminal shows the last lines it printed, and after the last
# attempt the error says what failed. Secrets reach the program through
# `--environment` or `--stdin` and never through its arguments, which it checks.
# The settings say how many times to try (`attempts`), how many seconds apart
# (`delay`) and how many seconds each try may take (`timeout`, none when null).
export def execute [
  what: string # What the program does, like "Listing the users"
  command: list<string> # The program and its arguments
  --environment: record = {} # More environment for the program, like a token
  --stdin: string = "" # What the program reads
  --secret # Whether its stdout is a secret, which the log leaves out
  --settings: record = {} # The attempts, delay and timeout
] {
  if ($command | is-empty) {
    error make { msg: $"($what): there is no program to run" }
  }
  let program = $command | first
  refuse-secret-arguments $what $command
  let settings = { attempts: 1, delay: 0, timeout: null } | merge $settings

  log $"($what)..."
  for attempt in 1..$settings.attempts {
    let output = execute-once $command $environment $stdin $settings.timeout
    log-output $program $output $secret

    if $output.exit_code == 0 {
      log --quiet $"($what): done"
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

    log (
      $"($what): ($failure), trying again"
      + $" in ($settings.delay) seconds"
    )
    sleep ($settings.delay | into duration --unit sec)
  }
}

# Runs a program on a machine of the cluster through ssh, as the user of the
# cluster, with the key and the known hosts that user has in ~/.ssh, and
# returns its stdout, like `toh-cli execute` does for a program here.
export def remote [
  what: string # What the program does, like "Asking systemd on node1"
  machine: record # The machine, with its name, address and user
  port: int # The port of the shell of the cluster
  command: list<string> # The program and its arguments, on the machine
  --stdin: string = "" # What the program reads
  --secret # Whether its stdout is a secret, which the log leaves out
  --settings: record = {} # The attempts, delay and timeout
  --options: list<string> = [] # More options of ssh, like ConnectTimeout=5
] {
  (execute $what (ssh-command $machine $port $command --options $options)
    --stdin $stdin --secret=$secret --settings $settings)
}

# The command of ssh that runs a program on a machine of the cluster, which
# `toh-cli remote` runs.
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
# that the log redacts it from then on.
export def --env secret [
  key: string # Its key in cryl, like "valkey-admin-pass"
  --machine: string # Its machine, when it is no secret of the cluster
] {
  let value = match (secret-source) {
    "sops" => (open --raw (sops-path $key $machine))
    _ => (openbao-secret $key $machine)
  }
  remember $value
  $value
}

# A file that holds a secret, for a program that reads it only from a file,
# like a key of TLS. From sops, it is the file sops installed; from OpenBao, a
# file only the user can read in `XDG_RUNTIME_DIR`, which `toh-cli action`
# removes when the command ends.
export def --env secret-file [
  key: string # Its key in cryl, like "valkey-admin-private"
  --machine: string # Its machine, when it is no secret of the cluster
] {
  if (secret-source) == "sops" {
    let path = sops-path $key $machine
    remember (open --raw $path)
    return $path
  }

  private-file $key (secret $key --machine $machine)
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

# Backs up a folder, which a capability filled with what it exported, as one
# snapshot of the restic repository of the backups, tagged with the capability.
# Then it opens the snapshot again and runs the check of the capability on what
# it opened, so that a backup that does not open fails right away. It returns
# the id of the snapshot.
export def --env backup [
  capability: string # The capability, like "database"
  directory: string # The folder of what it exported
  check: closure # Checks the folder the snapshot opened into, like a dump
] {
  let environment = restic-environment
  let summary = (
    execute $"Backing up ($capability)"
      [restic backup --json --quiet --tag (backup-tag $capability) $directory]
      --environment $environment
  )
    | lines
    | each {|line| $line | from json }
    | where message_type == "summary"
    | last
  let opened = restore-backup $capability $summary.snapshot_id
  do --env $check $opened
  $summary.snapshot_id
}

# Opens a snapshot of the backups of a capability into a folder only the user
# can read, which `toh-cli action` removes when the command ends, and returns
# that folder, with the files as the capability backed them up.
export def --env restore-backup [
  capability: string # The capability, like "database"
  snapshot: string = "latest" # The id of the snapshot, the latest by default
] {
  let environment = restic-environment
  let tag = backup-tag $capability
  # NOTE: restic takes either the ids of snapshots or a filter, like a tag
  let query = if $snapshot == "latest" {
    [--tag $tag --latest "1"]
  } else {
    [$snapshot]
  }
  let found = (
    execute $"Finding the snapshot ($snapshot) of ($capability)"
      [restic snapshots --json ...$query]
      --environment $environment
  )
    | from json
    | where {|candidate| $tag in ($candidate.tags? | default []) }
  if ($found | is-empty) {
    error make { msg: $"There is no snapshot ($snapshot) of ($capability)" }
  }

  let picked = $found | last
  let target = private-directory $"restore-($capability)-($picked.short_id)"
  # NOTE: a snapshot keeps the absolute path of the folder it backed up, so
  # only that folder of it is opened, into the target
  (execute $"Opening the snapshot ($picked.short_id) of ($capability)"
    [restic restore $"($picked.id):($picked.paths | first)" --target $target
      --verify]
    --environment $environment)
    | ignore
  $target
}

# The snapshots of the backups, the newest last, of one capability or of all.
export def --env backups [
  capability?: string # The capability, like "database", every one by default
] {
  let tags = if $capability == null { [] } else {
    [--tag (backup-tag $capability)]
  }
  (
    execute "Listing the backups" [restic snapshots --json ...$tags]
      --environment (restic-environment)
  )
    | from json
    | each {|snapshot|
        {
          snapshot: $snapshot.short_id
          capability: (
            $snapshot.tags?
              | default []
              | where {|tag| $tag starts-with "toh-capability=" }
              | each {|tag| $tag | str replace "toh-capability=" "" }
              | first
          )
          time: $snapshot.time
        }
      }
}

# Makes the restic repository of the backups, which needs its password.
export def --env backup-init [] {
  let environment = restic-environment
  (execute $"Making the repository ($environment.RESTIC_REPOSITORY)"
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
  ^gum choose --header $"Pick the ($what):" ...$options | str trim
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
  ^gum input --placeholder $what | str trim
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
    ^gum input --password --placeholder $what | str replace --regex '\n$' ''
  }
  remember $value
  $value
}

# Writes one line to the log file of the run in logfmt, and tells the person in
# the terminal; in script mode the line goes to stderr instead. Every secret the
# run handed out is redacted from both.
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
    print -e ($message | redact)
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

# The address of OpenBao, for the commands that talk to it, like `toh login`.
export def openbao-address []: nothing -> string {
  let openbao = $env.TOH_CLI_OPENBAO? | default "{}" | from json
  let address = $openbao | get -o address
  if $address == null {
    error make { msg: "The cluster has no OpenBao to talk to" }
  }
  $address
}

def present [result: any] {
  let mode = mode
  let shown = if $mode.changes == "dry-run" {
    $env.TOH_CLI_PLAN? | default []
  } else {
    $result
  }
  if $shown == null {
    return
  }

  print (
    match $mode.output {
      "json" => ($shown | to json)
      "yaml" => ($shown | to yaml)
      "toml" => ($shown | toml)
      _ => ($shown | text)
    }
  )
}

def report [error: record] {
  log --level error $"Failed: ($error.msg? | default 'something went wrong')"
  $error.rendered?
    | default ""
    | ansi strip
    | lines
    | each { |line| log --quiet --level error $line }
    | ignore

  let file = $env.TOH_CLI_LOG?
  if $file != null and not (script) {
    print -e $"The whole log is in ($file)"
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
  choose TOH_CLI_SECRET_SOURCE [openbao sops]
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

def openbao-secret [key: string, machine: any] {
  let openbao = $env.TOH_CLI_OPENBAO? | default "{}" | from json
  let path = if $machine == null {
    $openbao.cluster
  } else {
    $"($openbao.machines)/($machine)"
  }

  let output = (
    execute $"Reading ($key) of ($path) from OpenBao"
      [bao kv get $"-mount=($openbao.mount)" "-format=json" $path]
      --environment ({ BAO_ADDR: (openbao-address) } | merge (tokens))
      --secret
  )
  # NOTE: the error of a parse shows the text it could not parse, which is
  # the secret, so it gets an error of its own
  let read = try {
    $output | from json
  } catch {
    error make { msg: $"OpenBao answered with no JSON for ($path)" }
  }

  let value = $read | get -o data.data | default {} | get -o $key
  if $value == null {
    error make { msg: $"OpenBao has no ($key) at ($path)" }
  }
  $value | into string
}

# NOTE: named after the process and not kept in the environment, because the
# catch of `toh-cli action` does not see what its try changed there
def files-directory [] {
  let runtime = $env.XDG_RUNTIME_DIR?
  if $runtime == null {
    error make {
      msg: "XDG_RUNTIME_DIR is not set, so there is no private place for files"
    }
  }
  $runtime | path join $"toh-($nu.pid)"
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
  { RESTIC_REPOSITORY: $repository, RESTIC_PASSWORD: (secret $backup.password) }
}

def backup-tag [capability: string]: nothing -> string {
  $"toh-capability=($capability)"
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

def confirm [what: string] {
  if not (interactive) {
    error make {
      msg: (
        $"($what) cannot be undone and there is nobody to ask, so it needs yes"
        + " or dry run"
      )
    }
  }

  let confirmed = try {
    ^gum confirm $"($what)? This cannot be undone."
    true
  } catch {
    false
  }
  if not $confirmed {
    error make { msg: $"($what): cancelled" }
  }
}

# NOTE: the tokens of OpenBao and the state of the run reach only the programs
# that get them through --environment
def execute-once [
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
    hide-env -i TOH_CLI_SECRETS TOH_CLI_PLAN BAO_TOKEN VAULT_TOKEN
    with-env $environment {
      $stdin
        | run-external ($command | first) ...($command | skip 1)
        | complete
    }
  }
}

def log-output [program: string, output: record, secret: bool] {
  let stdout = if $secret { [] } else { $output.stdout | lines }
  for line in $stdout {
    log --quiet --fields { program: $program, stream: stdout } $line
  }
  for line in ($output.stderr | lines) {
    log --quiet --fields { program: $program, stream: stderr } $line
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

  print -e $"The last lines of ($program):"
  for line in $tail {
    print -e $"  ($line | redact)"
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

def text []: any -> string {
  let value = $in
  if ($value | describe) == "string" {
    $value
  } else {
    $value | table --expand
  }
}

# NOTE: TOML has only a table at its top, so a result that is no record goes
# under `result`
def toml []: any -> string {
  let value = $in
  if ($value | describe | str starts-with "record") {
    $value | to toml
  } else {
    { result: $value } | to toml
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
