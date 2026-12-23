# Runs the real CLI of the repository against a fake cluster, to see how its
# commands look: `dev preview status`, `dev preview json backup list` or
# `dev preview --scenario cedar-down status`. It puts the script of the CLI
# together from every part that `self.lib.programs.cli.parts` holds, renders
# the fake data of each part into it with mustache, and swaps the `system.nu`
# of its core for the fake one in `src/nix/programs/cli/preview/`, which
# answers every call that reaches outside from the answers and the scenario.
# Every part fakes its own in the file of `self.lib.programs.cli.previews`
# under its name, its `preview.toml`: the answers of its call sites under
# `answers`, and the data its modules give it under `variables` and
# `environment`; the answers of the core, and the shared ones, are in
# `preview/answers.toml`. Nothing is built, so a change of the CLI shows right
# away. With `--check`, it checks instead that every call site has an answer
# in its part and every answer a call site, and that every tag of an output
# has a template and every template a tag.
#
# NOTE: the CLI of a deployment gets its parts and their data from the modules
# of a machine; here it gets every part of selfLib, from the dev shell, which
# writes their files as paths from the root of the repository, so that the
# preview reads them from the working tree
def --wrapped main [
  --scenario: string # A scenario of `preview/scenarios/`, by its name
  --check # Check the answers instead of running the CLI
  --root: string # The root of the repository, the one of git by default
  --parts: string # The JSON file of the parts of the CLI, from the dev shell
  ...arguments: string # The command of the CLI and its arguments
] {
  if $parts == null {
    error make { msg: "Missing --parts, which the dev shell passes" }
  }
  let root = $root | default (flake-root | str trim)
  let preview = $root | path join src nix programs cli preview
  let parts = parts $root $parts
  if $check {
    check $root $preview $parts
    return
  }

  let directory = directory
  let answers = answers $preview $parts $scenario
  let answers_file = $directory | path join answers.json
  $answers | to json | save --force $answers_file
  let cluster = cluster $parts
  let script = assemble $root $preview $directory $parts $cluster
  let templates = templates $parts $directory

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
  parts: list<record>
  cluster: record
]: nothing -> string {
  let cli = $root | path join src nix programs cli
  let library = $directory | path join library
  rm --recursive --force $library
  cp --recursive ($cli | path join library) $library
  cp --force ($preview | path join system.nu) ($library | path join toh-cli system.nu)

  let template = $directory | path join toh.mustache
  $parts
    | each {|part| open --raw $part.file }
    | str join "\n\n"
    | save --force $template
  let text = $cluster.variables | to json | ^mustache $template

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
def templates [parts: list<record>, directory: string]: nothing -> string {
  let templates = $directory | path join templates
  rm --recursive --force $templates
  mkdir $templates
  template-files $parts | each {|file| cp $file $templates } | ignore
  $templates
}

# The parts of the CLI in their order, with their files from the root, the
# call sites of their text, and their fakes
#
# NOTE: the variables of a part in selfLib are the text the module renders,
# like the version of the CLI; a fake is data, which the module would turn
# into JSON, so the fakes become JSON here
def parts [root: string, file: string]: nothing -> list<record> {
  open $file
    | each {|part|
        let fakes = if $part.preview == null {
          {}
        } else {
          open ($root | path join $part.preview)
        }
        let fake_variables = $fakes.variables?
          | default {}
          | items {|name, value| { name: $name, value: ($value | to json --raw) } }
          | reduce --fold {} {|variable, variables|
              $variables | insert $variable.name $variable.value
            }
        let text = $root | path join $part.file
        {
          name: $part.name
          file: $text
          outputDir: (if $part.outputDir == null {
            null
          } else {
            $root | path join $part.outputDir
          })
          sites: (call-sites-in [$text])
          answers: ($fakes.answers? | default {})
          variables: ($part.variables | merge $fake_variables)
          environment: ($fakes.environment? | default {})
        }
      }
}

# The data of the fake cluster: what the modules give every part, and the
# environment the CLI starts with
def cluster [parts: list<record>]: nothing -> record {
  {
    variables: ($parts | get variables | reduce --fold {} {|it, all| $all | merge $it })
    environment: ($parts | get environment | reduce --fold {} {|it, all| $all | merge $it })
  }
}

# The answers of the core and of every part, with the ones of the scenario
# over them
def answers [
  preview: string
  parts: list<record>
  scenario: any
]: nothing -> record {
  let answers = $parts
    | get answers
    | reduce --fold (open ($preview | path join answers.toml)) {|it, all|
        $all | merge $it
      }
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

# Fails when a call site has no answer in its part, or an answer has no call
# site in its part, or an answer of a scenario no call site, or an answer is
# like a shared answer that is not there
def check [root: string, preview: string, parts: list<record>] {
  let core = open ($preview | path join answers.toml)
  let answering = [
    {
      name: "core, in preview/answers.toml"
      sites: (call-sites-in (core-files $root))
      answers: ($core | reject shared)
    }
    ...$parts
  ]
  let sites = $answering | get sites | flatten
  let answers = $answering | get answers | reduce --fold {} {|it, all| $all | merge $it }
  let answered = $answers | columns
  let shared = $core.shared | columns

  let missing = $answering
    | each {|part|
        $part.sites
          | where {|id| $id not-in ($part.answers | columns) }
          | each {|id| $"($id), in the part ($part.name)" }
      }
    | flatten
  let unused = $answering
    | each {|part|
        $part.answers
          | columns
          | where {|id| $id not-in $part.sites }
          | each {|id| $"($id), in the part ($part.name)" }
      }
    | flatten
  let unknown_shared = $answers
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
    ...(check-templates $root $parts)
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
def check-templates [root: string, parts: list<record>]: nothing -> list<string> {
  let tags = (core-files $root) ++ ($parts | get file)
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
  let templates = template-files $parts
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

# NOTE: like the package of the CLI, only the `.mustache` files right in the
# `outputDir` of a part, and not those of its folders
def template-files [parts: list<record>]: nothing -> list<string> {
  $parts
    | get outputDir
    | compact
    | each {|directory| glob ($directory | path join "*.mustache") }
    | flatten
    | sort
}

# The files of the core of the CLI
def core-files [root: string]: nothing -> list<string> {
  [($root | path join src nix programs cli library toh-cli mod.nu)]
}

# The ids of the call sites of some files of the CLI
def call-sites-in [files: list<string>]: nothing -> list<string> {
  $files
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
