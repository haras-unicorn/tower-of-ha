# Measures how long the NixOS tests take to evaluate, without building or
# running any of them, so a change to the evaluation can be compared before and
# after. The tests evaluate one after the other, so they do not slow each other
# down, and without the evaluation cache, so every run evaluates for real.
def main [
  filter: string # A regex of the test names, for example one service.
] {
  let flake = $"git+file://(pwd)"
  let system = ^nix eval --impure --raw --expr builtins.currentSystem
  let tests = $"($flake)#lib.($system).nixosTests"

  let selected = ^nix eval --json $tests --apply builtins.attrNames
    | from json
    | where {|name| $name =~ $filter }
  if ($selected | is-empty) {
    error make { msg: $"no test matches '($filter)'" }
  }

  print $"== evaluating ($selected | length) tests, one per process"
  let alone = $selected | each {|name|
    let tier = evaluate [eval --json $"($tests).($name).tier"]
    let test = evaluate [path-info --derivation $"($tests).($name)"]
    print $"-- ($name): ($test.seconds)s, its tier ($tier.seconds)s"
    { name: $name, tier: $tier, test: $test }
  }

  print "== evaluating them all in one process"
  let names = $selected | each {|name| $'"($name)"' } | str join " "
  let apply = 'tests: builtins.map (name: tests.${name}.drvPath) [ ' + $names + ' ]'
  let together = evaluate [eval --json $tests --apply $apply]

  print "\n== one per process"
  $alone
    | each {|row|
      {
        test: $row.name
        "tier (s)": $row.tier.seconds
        "test (s)": $row.test.seconds
        "cpu (s)": $row.test.cpu
        "heap (MiB)": $row.test.heap
      }
    }
    | table
    | print

  let tiers = $alone | get tier.seconds | math sum | math round --precision 1
  let sum = $alone | get test.seconds | math sum | math round --precision 1
  let shared = $sum / $together.seconds | math round --precision 1
  print ""
  print $"one per process: ($sum)s, plus ($tiers)s to read their tiers"
  print $"all in one process: ($together.seconds)s, ($together.cpu)s of cpu, ($together.heap) MiB of heap"
  print $"one process is ($shared) times as fast as one per test"
}

# Runs nix with its statistics turned on, and returns the wall time and the
# statistics worth comparing
def evaluate [arguments: list<string>]: nothing -> record {
  let started = date now
  let result = with-env { NIX_SHOW_STATS: "1" } {
    ^nix ...$arguments --no-eval-cache | complete
  }
  let seconds = ((date now) - $started) / 1sec | math round --precision 1
  if $result.exit_code != 0 {
    error make { msg: $"nix ($arguments | str join ' ') failed:\n($result.stderr)" }
  }

  let stats = statistics of $result.stderr
  {
    seconds: $seconds
    cpu: ($stats.cpuTime? | default 0 | math round --precision 1)
    heap: (($stats.gc?.heapSize? | default 0) / 1024 / 1024 | math round)
  }
}

# Nix prints its statistics as indented JSON at the end of its error output,
# after any warnings
def "statistics of" [stderr: string]: nothing -> record {
  let lines = $stderr | lines
  let starts = $lines | enumerate | where item == "{" | get index
  if ($starts | is-empty) {
    error make { msg: $"nix printed no statistics:\n($stderr)" }
  }
  $lines | skip ($starts | last) | str join "\n" | from json
}
