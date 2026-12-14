def main [
  --jobs (-j): int = 1
  --filter (-f): string = ""
  --tier: int = 1
  --all (-a): string
  --tail (-t): int = 40
  --prefetch (-p)
  --compare (-c): string
] {
  if $jobs < 1 {
    error make { msg: "--jobs must be at least 1" }
  }
  if $tier < 1 or $tier > 3 {
    error make { msg: "--tier must be 1, 2 or 3" }
  }

  let flake = $"git+file://(pwd)"
  let system = ^nix eval --impure --raw --expr builtins.currentSystem
  let tests = $"($flake)#lib.($system).nixosTests"

  if $compare != null {
    let rev = ^git rev-parse $compare | str trim
    compare (derivations at $"($flake)?rev=($rev)" $system $filter $jobs) (derivations at $flake $system $filter $jobs)
    return
  }

  let selected = ^nix eval --json $tests --apply builtins.attrNames
    | from json
    | where {|name| $name =~ $filter }
  if ($selected | is-empty) {
    error make { msg: $"no test matches '($filter)'" }
  }

  let tracks = tracks of $flake $selected
  let always = if $all == null { [] } else {
    $selected | where {|name| $name =~ $all }
  }

  if $prefetch {
    let picked = $tracks | par-each --threads $jobs {|track|
      evaluate $tests $track.tests $tier $always
        | where derivation != null
    } | flatten

    let inputs = $picked
      | each {|test| inputs of $test.derivation }
      | flatten
      | uniq
    print $"== building ($inputs | length) inputs of ($picked | length) tests"
    ^nix build --no-link --print-build-logs ...($inputs | each {|input| $"($input)^*" })
    for test in $picked {
      keep inputs $test.name $test.derivation
    }

    return
  }

  let results = $tracks | par-each --keep-order --threads $jobs {|track|
    print $"== track ($track.name): evaluating ($track.tests | length) tests"
    let evaluated = try {
      evaluate $tests $track.tests $tier $always
    } catch {
      null
    }
    if $evaluated == null {
      print $"-- track ($track.name): failed to evaluate, see its error above"
      $track.tests | each {|name|
        { name: $name, status: "failed", derivation: null }
      }
    } else {
      $evaluated | each {|test| run-test $test }
    }
  } | flatten

  let passed = $results | where status == "passed" | length
  let left_out = $results | where status == "left out" | length
  let failed = $results | where status == "failed"

  for test in $failed {
    print $"\n== ($test.name): the last ($tail) lines of its log"
    if $test.derivation == null {
      print "it did not evaluate, see its error above"
    } else {
      try {
        ^nix log $test.derivation | lines | last $tail | str join "\n" | print
      } catch {
        print "no log found"
      }
    }
  }

  let ran = $results | where status != "left out" and derivation != null
  if not ($ran | is-empty) {
    print "\n== how long each test took, longest first"
    $ran
      | sort-by seconds --reverse
      | each {|test| $"  ($test.seconds)s ($test.name) ($test.status)" }
      | str join "\n"
      | print
  }

  print ""
  print $"($passed) passed, ($failed | length) failed, ($left_out) left out"
  if not ($failed | is-empty) {
    print ($failed | each {|test| $"  ($test.name)" } | str join "\n")
    exit 1
  }
}

# The tests that share one evaluation, a service and its faults, go into one
# track, and every other test is a track of its own
def "tracks of" [flake: string, selected: list<string>]: nothing -> list<record> {
  let apply = "test: builtins.mapAttrs (name: _: test.track name) test.faultTests"
  let shared = ^nix eval --json $"($flake)#lib.test" --apply $apply
    | from json
    | transpose name tests
    | each {|track|
      { name: $track.name, tests: ($track.tests | where {|name| $name in $selected }) }
    }
    | where {|track| not ($track.tests | is-empty) }
  let taken = $shared | each {|track| $track.tests } | flatten
  let alone = $selected
    | where {|name| $name not-in $taken }
    | each {|name| { name: $name, tests: [ $name ] } }
  $shared | append $alone | sort-by name
}

# Evaluates the tests of a track in one process, and returns the tier of each
# and the derivation of each that runs: its tier is at most the one asked for,
# or its name matches --all; building a derivation evaluates nothing again
def evaluate [
  tests: string
  names: list<string>
  tier: int
  always: list<string>
]: nothing -> list<record> {
  let apply = [
    "tests: builtins.map (name: let test = tests.${name}; runs = test.tier <= "
    ($tier | into string)
    " || builtins.elem name "
    (nix list $always)
    "; in { inherit name; inherit (test) tier; "
    "derivation = if runs then test.drvPath else null; }) "
    (nix list $names)
  ] | str join
  ^nix eval --json $tests --apply $apply | from json
}

def run-test [test: record]: nothing -> record {
  if $test.derivation == null {
    print $"-- ($test.name): tier ($test.tier), left out"
    return { name: $test.name, status: "left out", derivation: null }
  }

  print $"== ($test.name)"
  let output = roots of $test.name | path join "output"
  rm --force $output
  let started = date now
  let passed = try {
    ^nix build --out-link $output --print-build-logs $"($test.derivation)^*"
    true
  } catch {
    false
  }
  try { keep inputs $test.name $test.derivation }
  let status = if $passed { "passed" } else { "failed" }
  let seconds = ((date now) - $started) / 1sec | math round
  print $"-- ($test.name): ($status) in ($seconds)s"
  { name: $test.name, status: $status, seconds: $seconds, derivation: $test.derivation }
}

# The folder of the roots of a test, result-test/<name>: `output` when it
# passed, `input`, `input-1` and so on for what it is built from, its
# machines and driver, and `build` for everything they are built from. A
# garbage collection keeps what a root points to, but a test's output alone does
# not hold on to its machines, so it keeps both, and the machines do not hold on
# to what they were built from, like sources and cryl, which a change needs to
# build them again.
def "roots of" [name: string]: nothing -> string {
  let folder = "result-test" | path join $name
  mkdir $folder
  $folder
}

# Replaces the roots of what a test is built from with those of its derivation
# now, so that the roots of an older one do not pile up
def "keep inputs" [name: string, derivation: string] {
  let folder = roots of $name
  for link in (glob ($folder | path join "input*")) {
    rm $link
  }
  let inputs = inputs of $derivation | each {|input| $"($input)^*" }
  ^nix build --out-link ($folder | path join "input") ...$inputs
  keep build $folder $derivation
}

# Keeps everything a test is built from: every derivation and every output of
# them in the store, the ones Nix builds while it evaluates the test included,
# when the test uses what they made, like the sops files cryl makes
#
# NOTE: the collection keeps the outputs of a derivation it keeps only with
# keep-outputs, which is a setting of the daemon for the whole host, so one
# file in the store refers to all of them instead, and a root keeps that file
def "keep build" [folder: string, derivation: string] {
  let closure = $folder | path join "build.json"
  ^nix-store --query --requisites --include-outputs $derivation
    | lines
    | to json
    | save --force $closure
  let expression = [
    'builtins.toFile "toh-test-build" (builtins.concatStringsSep "\n" '
    '(builtins.map builtins.storePath (builtins.fromJSON (builtins.readFile '
    ($closure | path expand | to json)
    '))))'
  ] | str join
  let file = ^nix eval --impure --raw --expr $expression
  ^nix-store --add-root ($folder | path join "build") --realise $file | ignore
  rm $closure
}

def "inputs of" [derivation: string]: nothing -> list<string> {
  ^nix-store --query --references $derivation
    | lines
    | where {|path| $path ends-with ".drv" }
}

# The derivation of every test whose name matches the filter, whatever its
# tier, evaluated in tracks like a run
def "derivations at" [
  flake: string
  system: string
  filter: string
  jobs: int
]: nothing -> list<record> {
  let tests = $"($flake)#lib.($system).nixosTests"
  let selected = ^nix eval --json $tests --apply builtins.attrNames
    | from json
    | where {|name| $name =~ $filter }
  tracks of $flake $selected | par-each --threads $jobs {|track|
    print $"== ($flake): evaluating track ($track.name)"
    evaluate $tests $track.tests 3 [] | select name derivation
  } | flatten
}

# Prints the tests whose derivation is not the same in both lists, and fails
# if there are any
def compare [before: list<record>, after: list<record>] {
  let names = $before | append $after | get name | uniq | sort
  let changed = $names | each {|name|
    let old = ($before | where name == $name).0?.derivation?
    let new = ($after | where name == $name).0?.derivation?
    if $old == $new { null } else { { name: $name, before: $old, after: $new } }
  } | compact

  for test in $changed {
    print $"\n== ($test.name)"
    print $"  before: ($test.before | default 'not there')"
    print $"  after:  ($test.after | default 'not there')"
  }
  print ""
  print $"(($names | length) - ($changed | length)) the same, ($changed | length) changed"
  if not ($changed | is-empty) {
    print "nix-diff <before> <after> shows why a derivation changed"
    exit 1
  }
}

# Test names hold no quotes, so they go into Nix as they are
def "nix list" [names: list<string>]: nothing -> string {
  "[ " + ($names | each {|name| $'"($name)"' } | str join " ") + " ]"
}
