use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let time_capability = r#'{{{TOH_CLI_TIME}}}'# | from json

# Ask every machine that serves time what time it is over NTP, and show it,
# with how far it is from the clock of this machine and how long the question
# took there and back, which NTP takes out of the time it says
def "main time" [] {
  toh-cli action {
    for server in ($time_capability.servers | transpose machine address) {
      (toh-cli output "time-server" (time-ask $server.machine $server.address)
        --subject $server.machine)
    }
  }
}

# NOTE: ntpdate prints the offset of the clock of the server from this one,
# and the delay of the round trip, both in seconds, like
# `server 10.0.0.1, stratum 2, offset -0.000041, delay 0.02574`
def time-ask [machine: string, address: string]: nothing -> record {
  let asked = { machine: $machine, address: $address }
  try {
    let printed = (toh-cli external execute "time-query"
      $"Asking ($machine) what time it is"
      [ntpdate -q -u -t ($time_capability.timeout | into string) $address]
      --subject $machine)
    let answers = $printed
      | parse --regex 'offset (?<offset>[-+]?[0-9.]+), delay (?<delay>[0-9.]+)'
    if ($answers | is-empty) {
      error make { msg: $"ntpdate printed no time of ($machine)" }
    }
    let answer = $answers | first
    let offset = $answer.offset | into float
    let time = (date now) + ($offset * 1sec)
    $asked | merge {
      time: ($time | format date "%H:%M:%S%.3f")
      offset: ($offset * 1000 | math round --precision 1)
      delay: (($answer.delay | into float) * 1000 | math round --precision 1)
      problem: null
    }
  } catch {|error|
    toh-cli stop-on-interrupt $error
    $asked | merge { time: null, offset: null, delay: null, problem: $error.msg }
  }
}
