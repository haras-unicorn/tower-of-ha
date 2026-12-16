use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let proxy_capability = r#'{{{TOH_CLI_PROXY}}}'# | from json

# Show for every machine that runs a proxy whether it takes connections on
# every port the services of the cluster have on the proxies
def "main proxy" [] {
  toh-cli action {
    for proxy in ($proxy_capability.proxies | transpose machine address) {
      let ports = $proxy_capability.ports
        | each {|port| proxy-port $proxy.machine $proxy.address $port }
      (toh-cli output "proxy-machine"
        { machine: $proxy.machine, address: $proxy.address, ports: $ports }
        --subject $proxy.machine)
    }
  }
}

# NOTE: socat connects, sends nothing and closes, so it only says whether the
# port takes the connection; the subject is the machine and the port, like
# `ash-443`
def proxy-port [machine: string, address: string, port: record]: nothing -> record {
  let timeout = $proxy_capability.timeout | into string
  let target = $"($address):($port.port)"
  let problem = try {
    (toh-cli external execute "proxy-connect"
      $"Connecting to ($target)"
      [socat -u -T $timeout OPEN:/dev/null
        $"TCP:($target),connect-timeout=($timeout)"]
      --subject $"($machine)-($port.port)")
      | ignore
    null
  } catch {|error|
    toh-cli stop-on-interrupt $error
    $error.msg
  }
  {
    port: $port.port
    services: ($port.services | str join ", ")
    problem: $problem
  }
}
