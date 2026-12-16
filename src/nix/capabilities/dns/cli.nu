use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let dns_capability = r#'{{{TOH_CLI_DNS}}}'# | from json

# Ask every machine that serves DNS for a name, like
# `toh dns forgejo.service.toh`, and show what each of them answers, and
# whether they agree
def "main dns" [
  name?: string # The name to look up, asked for when missing
  --type: string = "A" # The type of the record, like A, AAAA or SRV
] {
  toh-cli action {
    let name = toh-cli ask "the name to look up" --value $name
    let servers = $dns_capability.servers
      | items {|machine, address| dns-ask $machine $address $name $type }
    let answers = $servers
      | where problem == null
      | each {|server| $server.answers }
    let agree = ($answers | uniq | length) <= 1
    (toh-cli output "dns-lookup"
      { name: $name, type: $type, servers: $servers, agree: $agree }
      --subject $name)
  }
}

def dns-ask [
  machine: string
  address: string
  name: string
  type: string
]: nothing -> record {
  let timeout = $dns_capability.timeout | into string
  let answer = try {
    let printed = (toh-cli external execute "dns-query"
      $"Asking ($machine) for ($name)"
      [dig +short $"+time=($timeout)" +tries=1 $"@($address)" $type $name]
      --subject $machine)
    {
      answers: ($printed | lines | where {|line| $line != "" } | sort)
      problem: null
    }
  } catch {|error|
    toh-cli stop-on-interrupt $error
    { answers: [], problem: $error.msg }
  }
  { machine: $machine, address: $address } | merge $answer
}
