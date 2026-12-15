# Checks that Ctrl+C ends the whole CLI: in every part of the CLI and in its
# core, every try has a catch, and every catch starts with
# `stop-on-interrupt $error`, or `exit-on-interrupt $error` in the one of
# `toh-cli action`, or `if (interrupted $error)` in the background job of the
# spinner, which ends on it, since Nushell raises Ctrl+C as an error that a
# catch would otherwise take for a failure and go on. `dev check` runs it.
#
# NOTE: the `system.nu` of the core and its fake are left out: they only
# report what happened to the core, which decides
def main [
  --root: string # The root of the repository
] {
  let cli = $root | path join src nix programs cli
  let files = (
    (glob ($cli | path join toh "*.nu"))
    ++ (glob ($root | path join src nix "**" cli.nu))
    ++ [($cli | path join library toh-cli mod.nu)]
  )

  let problems = $files
    | each {|file|
        let text = open --raw $file
        let tries = $text | parse --regex '\btry\s*\{' | length
        let catches = $text | parse --regex '\}\s*catch\b' | length
        let stopping = (
          $text
            | parse --regex (
                'catch\s*\{\s*\|\s*error\s*\|\s*'
                + '((toh-cli )?(stop|exit)-on-interrupt \$error'
                + '|if \(interrupted \$error\))'
              )
            | length
        )
        let relative = $file | path relative-to $root
        [
          (if $tries != $catches {
            $"($relative): ($tries) tries, but ($catches) catches"
          })
          (if $stopping != $catches {
            (
              $"($relative): ($catches - $stopping) of ($catches) catches do"
              + " not start with stop-on-interrupt $error"
            )
          })
        ]
          | compact
      }
    | flatten

  if ($problems | is-not-empty) {
    $problems | each {|problem| print -e $problem } | ignore
    error make { msg: "Ctrl+C would not end the whole CLI" }
  }
  print $"Every catch of the (($files | length)) files of the CLI stops on Ctrl+C"
}
