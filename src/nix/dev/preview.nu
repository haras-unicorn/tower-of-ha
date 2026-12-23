# Runs the real CLI of the repository against a fake cluster, to see how its
# commands look: `dev preview status`, `dev preview json backup list` or
# `dev preview --scenario cedar-down status`. It puts the script of the CLI
# together from every part in the repository, renders the data of the fake
# cluster into it with mustache, and swaps the `system.nu` of its core for the
# fake one in `src/nix/programs/cli/preview/`, which answers every call that
# reaches outside from `answers.toml` and the scenario. Nothing is built, so a
# change of the CLI shows right away. With `--check`, it checks instead that
# every call site has an answer and every answer a call site, and that every
# tag of an output has a template and every template a tag.
#
# NOTE: the CLI of a deployment gets its parts and their data from the modules
# of a machine; here the parts are every `cli.nu` of the repository and the
# files of `toh/`
def --wrapped main [
  --scenario: string # A scenario of `preview/scenarios/`, by its name
  --check # Check the answers instead of running the CLI
  --root: string # The root of the repository, the one of git by default
  ...arguments: string # The command of the CLI and its arguments
] {
  let root = $root | default (flake-root | str trim)
  let preview = $root | path join src nix programs cli preview
  if $check {
    check $root $preview
    return
  }

  let directory = directory
  let answers = answers $preview $scenario
  let answers_file = $directory | path join answers.json
  $answers | to json | save --force $answers_file
  let cluster = open ($preview | path join cluster.toml)
  let script = assemble $root $preview $directory $cluster
  let templates = templates $root $directory

  let environment = $cluster.environment
    | items {|name, value| { name: $name, value: ($value | to json --raw) } }
    | reduce --fold {} {|variable, environment|
        $environment | insert $variable.name $variable.value
      }
  with-env ($environment | merge {
    TOH_CLI_PREVIEW_ANSWERS: $answers_file
    TOH_CLI_PREVIEW_DIRECTORY: $directory
    TOH_CLI_TEMPLATES: $templates
    XDG_STATE_HOME: ($directory | path join state)
  }) {
    exec $script ...$arguments
  }
}

# The script of the CLI, with the library of its core copied next to it and
# the fake `system.nu` in it
def assemble [
  root: string
  preview: string
  directory: string
  cluster: record
]: nothing -> string {
  let cli = $root | path join src nix programs cli
  let library = $directory | path join library
  rm --recursive --force $library
  cp --recursive ($cli | path join library) $library
  cp --force ($preview | path join system.nu) ($library | path join toh-cli system.nu)

  let files = (
    (glob ($cli | path join toh "*.nu") | sort)
    ++ (glob ($root | path join src nix "**" cli.nu) | sort)
  )
  let template = $directory | path join toh.mustache
  $files
    | each {|file| open --raw $file }
    | str join "\n\n"
    | save --force $template
  let variables = $cluster.variables
    | items {|name, value| { name: $name, value: ($value | to json --raw) } }
    | reduce --fold {
        TOH_CLI_VERSION: (open ($root | path join VERSION.txt) | str trim)
      } {|variable, variables| $variables | insert $variable.name $variable.value }
  let text = $variables | to json | ^mustache $template

  # NOTE: nu reads no NU_LIB_DIRS of the environment for a script, so the
  # script names the library of the CLI, the one it uses, itself
  let shebang = $"#!/usr/bin/env -S nu --include-path '($library)'"
  let script = $directory | path join toh
  $"($shebang)\n\n($text)" | save --force $script
  ^chmod 700 $script
  $script
}

# The templates of the outputs of every part, in one folder, like the package
# of the CLI has them
def templates [root: string, directory: string]: nothing -> string {
  let templates = $directory | path join templates
  rm --recursive --force $templates
  mkdir $templates
  template-files $root | each {|file| cp $file $templates } | ignore
  $templates
}

# The answers, with the ones of the scenario over them
def answers [preview: string, scenario: any]: nothing -> record {
  let answers = open ($preview | path join answers.toml)
  if $scenario == null {
    return $answers
  }

  let file = $preview | path join scenarios $"($scenario).toml"
  if not ($file | path exists) {
    let scenarios = scenarios $preview | str join ", "
    error make {
      msg: $"There is no scenario ($scenario), only ($scenarios)"
    }
  }
  $answers | merge deep (open $file)
}

# Fails when a call site has no answer, or an answer of `answers.toml` or of a
# scenario has no call site, or is like a shared answer that is not there
def check [root: string, preview: string] {
  let sites = call-sites $root
  let answers = open ($preview | path join answers.toml)
  let answered = $answers | columns | where {|id| $id != "shared" }
  let shared = $answers.shared | columns

  let missing = $sites | where {|id| $id not-in $answered }
  let unused = $answered | where {|id| $id not-in $sites }
  let unknown_shared = $answers
    | reject shared
    | items {|id, answer| { id: $id, like: $answer.like? } }
    | where {|answer| $answer.like != null and $answer.like not-in $shared }
    | each {|answer| $"($answer.id) is like ($answer.like)" }
  let stale = scenarios $preview
    | each {|scenario|
        open ($preview | path join scenarios $"($scenario).toml")
          | columns
          | where {|id| $id not-in $answered }
          | each {|id| $"($id) in the scenario ($scenario)" }
      }
    | flatten

  let problems = [
    ...($missing | each {|id| $"No answer for the call site ($id)" })
    ...($unused | each {|id| $"No call site for the answer ($id)" })
    ...($unknown_shared | each {|line| $"No shared answer: ($line)" })
    ...($stale | each {|line| $"No call site for ($line)" })
    ...(check-templates $root)
  ]
  if ($problems | is-not-empty) {
    $problems | each {|problem| print -e $problem } | ignore
    error make {
      msg: "The answers and templates of the preview do not match the CLI"
    }
  }
  print $"Every one of the (($sites | length)) call sites of the CLI has an answer"
  print "Every tag of an output of the CLI has a template"
}

# What is wrong with the templates of the outputs: a tag without a template, a
# template without a tag, or two templates of one tag
#
# NOTE: the core calls `output` without `toh-cli` in front, and shows what went
# wrong with templates too, through `show-problem`
def check-templates [root: string]: nothing -> list<string> {
  let tags = cli-files $root
    | each {|file|
        open --raw $file
          | parse --regex (
              '(?:^|[\s(])(?:toh-cli )?(?:output|show-problem)'
              + ' "(?<tag>[a-z0-9-]+)"'
            )
          | get tag
      }
    | flatten
    | uniq
  let templates = template-files $root
    | each {|file| $file | path parse | get stem }
  let doubled = $templates | uniq --repeated
  [
    ...($tags | where {|tag| $tag not-in $templates }
      | each {|tag| $"No template for the output ($tag)" })
    ...($templates | uniq | where {|tag| $tag not-in $tags }
      | each {|tag| $"No output for the template ($tag)" })
    ...($doubled | each {|tag| $"More than one template for the output ($tag)" })
  ]
}

# NOTE: a template sits next to the `cli.nu` of its part, and the ones of the
# core next to its module
def template-files [root: string]: nothing -> list<string> {
  let cli = $root | path join src nix programs cli
  glob ($root | path join src nix "**" cli.nu)
    | each {|file| $file | path dirname }
    | append $cli
    | each {|directory| glob ($directory | path join "*.mustache") }
    | flatten
    | sort
}

# The files of the parts of the CLI and of its core
def cli-files [root: string]: nothing -> list<string> {
  let cli = $root | path join src nix programs cli
  (
    (glob ($cli | path join toh "*.nu"))
    ++ (glob ($root | path join src nix "**" cli.nu))
    ++ [($cli | path join library toh-cli mod.nu)]
  )
}

# The ids of every call site of the CLI, from its parts and its core
def call-sites [root: string]: nothing -> list<string> {
  cli-files $root
    | each {|file|
        open --raw $file
          | parse --regex 'external [a-z-]+ "(?<id>[a-z0-9-]+)"'
          | get id
      }
    | flatten
    | uniq
    | sort
}

def scenarios [preview: string]: nothing -> list<string> {
  glob ($preview | path join scenarios "*.toml")
    | each {|file| $file | path parse | get stem }
    | sort
}

# NOTE: the log of a preview goes here too, and not with the logs of the real
# CLI
def directory []: nothing -> string {
  let runtime = $env.XDG_RUNTIME_DIR?
  if $runtime == null {
    error make {
      msg: "XDG_RUNTIME_DIR is not set, so there is no place for the script"
    }
  }
  let directory = $runtime | path join toh-dev-preview
  mkdir $directory
  ^chmod 700 $directory
  $directory
}
