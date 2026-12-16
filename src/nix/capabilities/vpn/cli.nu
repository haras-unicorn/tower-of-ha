use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let vpn_capability = r#'{{{TOH_CLI_VPN}}}'# | from json

# Ping every member of the vpn at its address, and show which ones answer and
# how long the ping took there and back
def "main vpn" [] {
  toh-cli action {
    for member in ($vpn_capability.members | transpose machine address) {
      (toh-cli output "vpn-member" (vpn-ping $member.machine $member.address)
        --subject $member.machine)
    }
  }
}

# NOTE: ping prints the round trip of its one packet like `time=0.42 ms`
def vpn-ping [machine: string, address: string]: nothing -> record {
  let pinged = { machine: $machine, address: $address }
  try {
    let printed = (toh-cli external execute "vpn-ping"
      $"Pinging ($machine) at ($address)"
      [ping -c 1 -W ($vpn_capability.timeout | into string) $address]
      --subject $machine)
    let round = $printed | parse --regex 'time=(?<time>[0-9.]+) ms'
    $pinged | merge {
      time: (if ($round | is-empty) { null } else { $round | first | get time })
      problem: null
    }
  } catch {|error|
    toh-cli stop-on-interrupt $error
    $pinged | merge { time: null, problem: $error.msg }
  }
}
