# The tests of the shared library, run by `dev check`. Each test is a named
# closure in the record of `main`, which runs all of them.

use std/assert
use toh *

const settings = { attempts: 2, delay: 0 }

def ran [exit_code: int, stdout: string, stderr: string] {
  { exit_code: $exit_code, stdout: $stdout, stderr: $stderr }
}

def main [] {
  let tests = {
    "retry returns the run that succeeded": {
      let output = retry "Succeeding" $settings { ran 0 "out" "" }
      assert equal $output.stdout "out"
    }

    "retry takes what until says succeeded": {
      let output = (
        retry "Finding it done already" $settings { ran 1 "" "already exists" }
          --until { |output| $output.stderr | str contains "already exists" }
      )
      assert equal $output.exit_code 1
    }

    "retry fails with the stderr of the last run": {
      let error = try {
        retry "Failing" $settings { ran 1 "" "broken" }
        null
      } catch { |error|
        $error.msg
      }
      assert ($error | str contains "Failing failed after 2 attempts")
      assert ($error | str contains "broken")
    }
  }

  $tests | items { |name, test|
    do $test
    print $"passed: ($name)"
  } | ignore

  print $"All (($tests | columns | length)) tests of the library passed"
}
