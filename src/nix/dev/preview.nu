# Shows how the commands of the CLI look with fake data, straight from the
# repository: it puts the script of the CLI together from every part in it,
# with the part of the previews, and runs `toh preview` with the words it gets,
# after the modes, like `dev preview json backup list`. With `--help`, it shows
# the help of the real command instead, like `dev preview backup list --help`.
#
# NOTE: the CLI of a deployment gets its parts and their data from the modules
# of the machine; here the parts are every `cli.nu` of the repository and the
# files of `toh/`, and the data of every part is null, which only the previews
# do without
def --wrapped main [...arguments: string] {
  let root = git rev-parse --show-toplevel | str trim
  let script = assemble $root

  if ($arguments | any {|argument| $argument in [-h --help] }) {
    exec $script ...$arguments
  }

  let modes = modes $root
  let leading = $arguments | take while {|argument| $argument in $modes }
  let words = $arguments | skip ($leading | length)
  exec $script ...$leading preview ...$words
}

def --env assemble [root: string]: nothing -> string {
  let cli = $root | path join src nix programs cli
  let variables = {
    TOH_CLI_VERSION: (open ($root | path join VERSION.txt) | str trim)
    TOH_CLI_PREVIEW: ($cli | path join preview data)
  }
  let files = (
    (glob ($cli | path join toh "*.nu") | sort)
    ++ (glob ($root | path join src nix "**" cli.nu) | sort)
  )
  let text = $files
    | each {|file| open --raw $file }
    | str join "\n\n"
    | render $variables

  # NOTE: nu reads no NU_LIB_DIRS of the environment for a script, so the
  # script names the library of the CLI, the one it uses, itself
  let library = $cli | path join library
  let shebang = $"#!/usr/bin/env -S nu --include-path '($library)'"
  let directory = directory
  let script = $directory | path join toh
  $"($shebang)\n\n($text)" | save --force $script
  ^chmod 700 $script
  $env.XDG_STATE_HOME = $directory | path join state
  $script
}

# NOTE: the variables are in triple braces, which mustache leaves unescaped
def render [variables: record]: string -> string {
  let text = $in
  $variables
    | items {|name, value| { name: $name, value: $value } }
    | reduce --fold $text {|variable, text|
        $text | str replace --all $"{{{($variable.name)}}}" $variable.value
      }
    | str replace --all --regex '\{\{\{[A-Z0-9_]+\}\}\}' "null"
}

# The commands that enter a mode, like `json`, from the part that has them
def modes [root: string]: nothing -> list<string> {
  open --raw ($root | path join src nix programs cli toh modes.nu)
    | parse --regex 'def --wrapped "main (?<mode>[a-z-]+)"'
    | get mode
}

# NOTE: the log of a preview goes here too, and not with the logs of the real
# CLI
def directory []: nothing -> string {
  let runtime = $env.XDG_RUNTIME_DIR?
  if $runtime == null {
    error make { msg: "XDG_RUNTIME_DIR is not set, so there is no place for the script" }
  }
  let directory = $runtime | path join toh-dev-preview
  mkdir $directory
  ^chmod 700 $directory
  $directory
}
