use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let preview_directory = r#'{{{TOH_CLI_PREVIEW}}}'#

# Show how a command looks with plausible fake data and without a cluster: the
# lines it shows on the way, then its result in the output mode, or the error
# it fails with. Every preview is one TOML file in `preview/data/`, named after
# its words, and without words it lists the previews and every command.
def "main preview" [
  ...words: string # The preview, like `backup list` or `deploy failed`
] {
  toh-cli action {
    let previews = preview-names
    if ($words | is-empty) {
      return { previews: $previews, commands: (preview-commands) }
    }

    let name = $words | str join "-"
    if $name not-in $previews {
      error make {
        msg: $"There is no preview ($name), only ($previews | str join ', ')"
      }
    }

    let preview = open ($preview_directory | path join $"($name).toml")
    for line in ($preview.log? | default []) {
      toh-cli log $line
    }
    if $preview.error? != null {
      error make { msg: $preview.error }
    }
    $preview.result? | preview-nulls
  }
}

def preview-names []: nothing -> list<string> {
  ls $preview_directory
    | get name
    | where {|path| ($path | path parse | get extension) == "toml" }
    | each {|path| $path | path parse | get stem }
    | sort
}

# Every command of the script, whose help `--help` shows
def preview-commands []: nothing -> list<string> {
  scope commands
    | get name
    | where {|name| $name starts-with "main " }
    | each {|name| $name | str replace --regex '^main' (application name) }
    | sort
}

# NOTE: TOML has no null, so a record in a list that leaves out a key the
# others have gets it as null, in the order the keys come first, which is what
# the real commands return there
def preview-nulls []: any -> any {
  let value = $in
  let type = $value | describe
  if ($type | str starts-with "record") {
    $value
      | items {|key, inner| { key: $key, value: ($inner | preview-nulls) } }
      | reduce --fold {} {|item, record| $record | insert $item.key $item.value }
  } else if ($type | str starts-with "list") or ($type | str starts-with "table") {
    let items = $value | each {|inner| $inner | preview-nulls }
    let records = $items | all {|inner| ($inner | describe) starts-with "record" }
    if ($items | is-empty) or not $records {
      return $items
    }
    let keys = $items | each {|inner| $inner | columns } | flatten | uniq
    $items | each {|inner|
      $keys | reduce --fold {} {|key, record|
        $record | insert $key ($inner | get -o $key)
      }
    }
  } else {
    $value
  }
}
