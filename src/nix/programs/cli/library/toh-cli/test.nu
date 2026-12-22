# The tests of the core of the CLI, run by `dev check`. Each test is a named
# closure in the record of `main`, which runs all of them in script mode, so
# that nothing asks and nothing writes a log file.

use std/assert
use toh-cli

# NOTE: the folder of the library, for a test that runs the core in a process
# of its own, to see what it prints
const library = path self | path dirname | path dirname

def main [] {
  $env.TOH_CLI_INTERACTION = "script"

  let tests = {
    "the modes default to text, ask and a terminal": {
      let mode = do {
        hide-env -i TOH_CLI_OUTPUT TOH_CLI_CHANGES TOH_CLI_INTERACTION
        toh-cli mode
      }
      assert equal $mode {
        output: "text"
        changes: "ask"
        interaction: "terminal"
      }
    }

    "a mode with a value that is no mode fails": {
      let error = with-env { TOH_CLI_OUTPUT: "xml" } {
        failure { toh-cli mode }
      }
      assert str contains $error "TOH_CLI_OUTPUT is xml"
    }

    "rerun refuses a mode that is set to something else": {
      let error = with-env { TOH_CLI_CHANGES: "dry-run" } {
        failure { toh-cli rerun "unused" TOH_CLI_CHANGES "yes" }
      }
      assert str contains $error "dry-run already"
    }

    "settings take the environment over the defaults": {
      let settings = with-env {
        TOH_CLI_BACKUP_ATTEMPTS: "5"
        TOH_CLI_DELAY: "2"
      } {
        toh-cli settings "backup" { attempts: 1, delay: 0, timeout: 30 }
      }
      assert equal $settings { attempts: 5, delay: 2, timeout: 30 }
    }

    "redact hides every secret behind one string": {
      let redacted = with-env { TOH_CLI_SECRETS: ["ab" "abcdefgh"] } {
        "short ab and long abcdefgh" | toh-cli redact
      }
      assert equal $redacted "short [redacted] and long [redacted]"
    }

    "logfmt quotes what needs quotes": {
      let line = toh-cli logfmt {
        level: "info"
        msg: "two words"
        said: 'a "quote"'
        empty: ""
        count: 3
      }
      assert equal $line (
        'level=info msg="two words" said="a \"quote\""'
        + ' empty="" count=3'
      )
    }

    "the address of the secret store comes from the environment": {
      let address = with-env {
        TOH_CLI_SECRET_STORE: ({ address: "https://secrets.test" } | to json)
      } {
        toh-cli secret-store-address
      }
      assert equal $address "https://secrets.test"
    }

    "a cluster without a secret store has no address of it": {
      let error = with-env {
        TOH_CLI_SECRET_STORE: ({ address: null } | to json)
      } {
        failure { toh-cli secret-store-address }
      }
      assert str contains $error "no secret store"
    }

    "a dry run shows a change and makes none": {
      let script = (
        "use toh-cli; toh-cli change 'Deleting it' --destructive it"
        + " { error make { msg: 'the change ran' } }"
      )
      let shown = with-env {
        TOH_CLI_CHANGES: "dry-run"
        TOH_CLI_OUTPUT: "json"
      } {
        ^$nu.current-exe --no-config-file --include-path $library -c $script
      }
      assert equal ($shown | from json) {
        tag: "dry-run"
        record: { change: "Deleting it", destructive: true }
      }
    }

    "a destructive change with nobody to ask needs yes or dry run": {
      let error = with-env { TOH_CLI_CHANGES: "ask" } {
        failure { toh-cli change "Deleting it" --destructive it { "deleted" } }
      }
      assert str contains $error "needs yes or dry run"
    }

    "yes makes a destructive change": {
      let result = with-env { TOH_CLI_CHANGES: "yes" } {
        toh-cli change "Deleting it" --destructive it { "deleted" }
      }
      assert equal $result "deleted"
    }

    "execute returns the stdout": {
      let stdout = (toh-cli external execute "test-print" "Printing"
        [nu -c "print out"])
      assert equal ($stdout | str trim) "out"
    }

    "execute logs the id and the subject of its call": {
      let file = $env.PWD | path join "result-toh-cli-test-call.log"
      with-env { TOH_CLI_LOG: $file } {
        (toh-cli external execute "test-call" "Printing" [nu -c "print out"]
          --subject "node1")
      }
      let logged = open --raw $file
      rm --force $file
      assert str contains $logged "call=test-call subject=node1"
    }

    "execute fails with what failed and how": {
      let error = failure {
        toh-cli external execute "test-fail" "Failing" [nu -c "exit 3"]
      }
      assert str contains $error "Failing failed: nu exited with 3"
    }

    "execute says how many times it tried": {
      let error = failure {
        (toh-cli external execute "test-fail" "Failing" [nu -c "exit 1"]
          --settings { attempts: 2, delay: 0 })
      }
      assert str contains $error "after 2 attempts"
    }

    "execute stops a program that takes too long": {
      let error = failure {
        (toh-cli external execute "test-sleep" "Sleeping" [nu -c "sleep 5sec"]
          --settings { timeout: 1 })
      }
      assert str contains $error "nu took longer than 1 seconds"
    }

    "execute refuses a secret on the command line": {
      let error = with-env { TOH_CLI_SECRETS: ["hunter2"] } {
        failure {
          (toh-cli external execute "test-leak" "Leaking"
            [nu -c "print hunter2"])
        }
      }
      assert str contains $error "a secret would go on the command line"
    }

    "execute gives a program the tokens only when asked": {
      let print_token = [nu -c 'print ($env.BAO_TOKEN? | default "none")']
      let hidden = with-env { BAO_TOKEN: "token" } {
        toh-cli external execute "test-token" "Printing the token" $print_token
      }
      let given = (
        toh-cli external execute "test-token" "Printing the token" $print_token
          --environment { BAO_TOKEN: "given" }
      )
      assert equal ($hidden | str trim) "none"
      assert equal ($given | str trim) "given"
    }

    "pick takes an option given as an argument": {
      assert equal (toh-cli pick "machine" [one two] --value "two") "two"
    }

    "pick refuses what is no option": {
      let error = failure { toh-cli pick "machine" [one two] --value "three" }
      assert str contains $error "There is no machine three"
    }

    "a private file is only the user's, and gone when the action ends": {
      let runtime = $env.PWD | path join "result-toh-cli-test-runtime"
      let directory = $runtime | path join $"toh-($nu.pid)"
      with-env { XDG_RUNTIME_DIR: $runtime } {
        toh-cli action {
          let path = toh-cli private-file "settings" "content"
          assert equal (open --raw $path) "content"
          assert equal (ls -l $path).0.mode "rw-------"
          assert equal (ls -l -D $directory).0.mode "rwx------"
        }
      }
      let gone = not ($directory | path exists)
      rm --recursive --force $runtime
      assert $gone
    }

    "pick takes the only option there is": {
      assert equal (toh-cli pick "machine" [one]) "one"
    }

    "pick with nobody to ask wants an argument": {
      let error = failure { toh-cli pick "machine" [one two] }
      assert str contains $error "Missing the machine: pass it as an argument"
    }

    "a secret from sops is the file of its key, and redacted": {
      let file = $env.CURRENT_FILE
      let secret = with-env {
        TOH_CLI_SECRET_SOURCE: "sops"
        TOH_CLI_SOPS: ({ test-pass: $file } | to json)
      } {
        let secret = toh-cli external secret "test-secret" "test-pass"
        let path = toh-cli external secret-file "test-secret" "test-pass"
        assert equal $path $file
        assert equal ("before" + $secret | toh-cli redact) "before[redacted]"
        $secret
      }
      assert equal $secret (open --raw $file)
    }

    "sops has no secrets of other machines": {
      let error = with-env {
        TOH_CLI_SECRET_SOURCE: "sops"
        TOH_CLI_SOPS: ({ test-pass: $env.CURRENT_FILE } | to json)
      } {
        failure {
          (toh-cli external secret "test-secret" "test-pass"
            --machine "some-other-machine")
        }
      }
      assert str contains $error "has only its own"
    }

    "sops says which secret it has not": {
      let error = with-env {
        TOH_CLI_SECRET_SOURCE: "sops"
        TOH_CLI_SOPS: "{}"
      } {
        failure { toh-cli external secret "test-secret" "missing-pass" }
      }
      assert str contains $error "Sops installed no missing-pass"
    }

    "a secret with nobody to ask comes from the environment": {
      let secret = with-env { TOH_CLI_TEST_PASSWORD: "hunter2" } {
        toh-cli ask-secret "the password" TOH_CLI_TEST_PASSWORD
      }
      assert equal $secret "hunter2"
    }

    "ssh quotes every argument for the shell of the machine": {
      let machine = { name: "node1", address: "10.0.0.1", user: "toh" }
      let command = (toh-cli ssh-command $machine 2222 [echo "it's here"]
        --options [ConnectTimeout=5])
      assert equal $command [
        ssh -p "2222" -o BatchMode=yes -o ConnectTimeout=5 toh@10.0.0.1 "--"
        r#''echo' 'it'\''s here''#
      ]
    }

    "scp takes the port of the shell with its own flag": {
      assert equal (toh-cli ssh-options 2222 --copy) [
        -P "2222" -o BatchMode=yes
      ]
    }
  }

  $tests | items { |name, test|
    do $test
    print $"passed: ($name)"
  } | ignore

  print $"All (($tests | columns | length)) tests of the CLI core passed"
}

def failure [task: closure] {
  try {
    do $task
    null
  } catch { |error|
    $error.msg
  }
}
