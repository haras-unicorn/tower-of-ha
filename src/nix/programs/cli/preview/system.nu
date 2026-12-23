# The fake of `toh-cli/system.nu` that `dev preview` runs the CLI with: every
# call that would reach the system outside of the CLI gets the answer of its id
# and subject from the answers of its part and of the core instead, merged
# with the scenario, which
# `dev preview` hands it in TOH_CLI_PREVIEW_ANSWERS. It reaches nothing outside
# itself, apart from a call whose answer says `real`, like a step of the CLI,
# which runs the CLI again.

# Answers a program with what its answer says it printed, after its delay.
export def execute [
  id: string # The id of the call site, like "status-systemd"
  subject: any # What the call is about, like a machine, or null
  command: list<string> # The program and its arguments
  stdin: string # What the program reads
]: nothing -> record<stdout: string, stderr: string, exit_code: int> {
  let answer = answer $id $subject
  if $answer.real {
    return (
      $stdin
        | run-external ($command | first) ...($command | skip 1)
        | complete
    )
  }

  sleep ($answer.delay * 1sec)
  {
    stdout: ($answer.stdout | render $id $subject)
    stderr: ($answer.stderr | render $id $subject)
    exit_code: $answer.exit_code
  }
}

# Says what would take the terminal, and answers with its exit code.
export def execute-attached [
  id: string # The id of the call site, like "shell-session"
  subject: any # What the call is about, like a machine, or null
  command: list<string> # The program and its arguments
]: nothing -> int {
  let answer = answer $id $subject
  print $"\(preview\) ($command | first) would take the terminal here"
  sleep ($answer.delay * 1sec)
  $answer.exit_code
}

# Answers whether something is mounted with `mounted` of the answer.
export def mounted-at [
  id: string # The id of the call site, like "s3-backup-mount"
  subject: any # What the call is about, like a machine, or null
  path: string # The path, like a folder of `mount-directory`
]: nothing -> bool {
  (answer $id $subject).mounted
}

# Answers a file of sops with a fake secret named after its key.
export def read-file [
  id: string # The id of the call site, like "kv-password"
  subject: any # What the call is about, like the key of the secret
  path: string # The path of the file
]: nothing -> string {
  answer $id $subject | ignore
  $"fake-($subject)"
}

# The answer of a call: the defaults, then the shared answer it is `like`,
# then its own, then the one of its subject in `on`
def answer [id: string, subject: any]: nothing -> record {
  let answers = open $env.TOH_CLI_PREVIEW_ANSWERS
  let own = $answers | get -o $id
  if $own == null {
    error make {
      msg: (
        $"The preview has no answer for ($id); add one to the"
        + " preview.toml of its part, in self.lib.programs.cli.previews"
      )
    }
  }

  let shared = if $own.like? == null {
    {}
  } else {
    $answers.shared | get $own.like
  }
  let specific = if $subject == null {
    {}
  } else {
    $own.on? | default {} | get -o $subject | default {}
  }
  {
    stdout: ""
    stderr: ""
    exit_code: 0
    delay: 0
    mounted: false
    real: false
  }
    | merge $shared
    | merge ($own | reject -o like on)
    | merge $specific
}

# NOTE: an answer names the subject of its call with mustache, like a secret
# that the secret store answers under its key
def render [id: string, subject: any]: string -> string {
  let template = $in
  if not ($template | str contains "{{") {
    return $template
  }

  let directory = $env.TOH_CLI_PREVIEW_DIRECTORY
  let file = $directory | path join $"answer-($nu.pid).mustache"
  $template | save --force $file
  let rendered = (
    { id: $id, subject: ($subject | default "") }
      | to json
      | ^mustache $file
  )
  rm --force $file
  $rendered
}
