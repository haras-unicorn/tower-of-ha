# The shared library of the Nushell scripts of ToH. The built scripts find it
# through the `libraries` of `writeNushellApplication`, and the dev shell
# through `NU_LIB_DIRS`, so a script says `use toh *`.

# Runs a task until it succeeds and returns the record of `complete` of the
# run that did. A run succeeds when `until` says so, by default when it exits
# with 0. After the last attempt fails, it raises an error with what the last
# run printed to stderr.
export def retry [
  what: string # What the task does, for the log, like "Adding the OAuth provider"
  settings: record # How often to try (`attempts`) and how many seconds apart (`delay`)
  task: closure # One attempt, which returns the record of `complete`
  --until: closure # Whether a run succeeded, given its record of `complete`
] {
  print $"($what)..."
  for attempt in 1..$settings.attempts {
    let output = do $task
    let succeeded = if $until == null {
      $output.exit_code == 0
    } else {
      do $until $output
    }

    if $succeeded {
      print $"($what): done"
      return $output
    }

    if $attempt == $settings.attempts {
      error make {
        msg: (
          $"($what) failed after ($settings.attempts) attempts"
          + $":\n($output.stderr)"
        )
      }
    }

    print (
      $"($what): attempt ($attempt) failed"
      + $" with exit code ($output.exit_code)"
      + $", stdout '($output.stdout)'"
      + $" and stderr '($output.stderr)'"
      + $", retrying in ($settings.delay) seconds..."
    )
    sleep ($settings.delay | into duration --unit sec)
  }
}
