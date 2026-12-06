# The tests of the shared library, run by `dev check`.

use std/assert
use toh *

const settings = { attempts: 2, delay: 0 }

def ran [exit_code: int, stdout: string, stderr: string] {
  { exit_code: $exit_code, stdout: $stdout, stderr: $stderr }
}

def "test retry returns the run that succeeded" [] {
  let output = retry "Succeeding" $settings { ran 0 "out" "" }
  assert equal $output.stdout "out"
}

def "test retry takes what until says succeeded" [] {
  let output = (
    retry "Finding it done already" $settings { ran 1 "" "already exists" }
      --until { |output| $output.stderr | str contains "already exists" }
  )
  assert equal $output.exit_code 1
}

def "test retry fails with the stderr of the last run" [] {
  let error = try {
    retry "Failing" $settings { ran 1 "" "broken" }
    null
  } catch { |error|
    $error.msg
  }
  assert ($error | str contains "Failing failed after 2 attempts")
  assert ($error | str contains "broken")
}

def main [] {
  test retry returns the run that succeeded
  test retry takes what until says succeeded
  test retry fails with the stderr of the last run
  print "All tests of the library passed"
}
