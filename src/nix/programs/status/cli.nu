use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let status_program = r#'{{{TOH_CLI_STATUS}}}'# | from json

# Show how the cluster is: for every machine, as soon as it is checked, whether
# it answers over ssh, the state of systemd and its failed units, and whether
# each copy of a service on it passes its health check; then the alerts that
# fire, when the cluster has alerts
def "main status" [
  --machine: string # Only this machine, every machine by default
] {
  toh-cli action {
    let all = $status_program.machines | columns
    let names = if $machine == null {
      $all
    } else {
      [(toh-cli pick "machine" $all --value $machine)]
    }
    let machines = $names
      | each { |name| $status_program.machines | get $name | merge { name: $name } }
    let checks = $machines | each { |machine| $machine.checks } | flatten
    let needs_tls = $checks | any { |check| $check.tls }
    let keys = $status_program.keys

    let ca = if $needs_tls or $status_program.alerts != null {
      toh-cli external secret-file "status-authority" $keys.ca
    }
    let tls = if $needs_tls {
      {
        ca: $ca
        public: (toh-cli external secret-file "status-certificate" $keys.public)
        private: (toh-cli external secret-file "status-key" $keys.private)
      }
    }

    for machine in $machines {
      (toh-cli output "status-machine" (status-machine $machine $tls)
        --subject $machine.name)
    }
    let alerts = status-alerts $ca
    if $alerts != null {
      toh-cli output "status-alerts" $alerts
    }
  }
}

def status-machine [machine: record, tls: any]: nothing -> record {
  let systemd = status-systemd $machine
  {
    name: $machine.name
    reachable: ($systemd != null)
    state: (if $systemd == null { null } else { $systemd.state })
    failed: (if $systemd == null { [] } else { $systemd.failed })
    services: (
      $machine.checks | each { |check| status-check $machine $check $tls }
    )
  }
}

# The state of systemd and its failed units, or null when the machine does not
# answer over ssh
#
# NOTE: is-system-running exits with an error when the state is not running,
# which is what it reports, so the script ends with true
def status-systemd [machine: record]: nothing -> any {
  let script = (
    "systemctl is-system-running;"
    + " systemctl list-units --failed --plain --no-legend --no-pager;"
    + " true"
  )
  let output = try {
    (toh-cli external remote "status-systemd"
      $"Asking systemd on ($machine.name)"
      $machine $status_program.port [sh -c $script]
      --options [$"ConnectTimeout=($status_program.timeout)"]
      --settings { timeout: ($status_program.timeout * 2) })
  } catch {|error|
    toh-cli stop-on-interrupt $error
    null
  }
  if $output == null {
    return null
  }

  let lines = $output | lines | where { |line| $line != "" }
  {
    state: ($lines | first)
    failed: ($lines | skip 1 | each { |line| $line | split row " " | first })
  }
}

# NOTE: the subject of a check is its machine and its backend, like
# `node1-database`
def status-check [machine: record, check: record, tls: any]: nothing -> record {
  let subject = $"($machine.name)-($check.backend)"
  let problem = try {
    if $check.protocol in [http https] {
      status-http $subject $check $tls
    } else {
      status-tcp $subject $check $tls
    }
  } catch { |error|
    toh-cli stop-on-interrupt $error
    $error.msg
  }
  { name: $check.backend, healthy: ($problem == null), problem: $problem }
}

# Null when the copy answers with the status its check expects, or what went
# wrong
def status-http [subject: string, check: record, tls: any]: nothing -> any {
  let scheme = if $check.tls { "https" } else { "http" }
  let url = $"($scheme)://($check.host):($check.port)($check.path)"
  let certificates = if $check.tls {
    [--cacert $tls.ca --cert $tls.public --key $tls.private]
  } else {
    []
  }
  let code = (toh-cli external execute "status-check-http"
    $"Checking ($check.backend) at ($url)"
    [curl --silent --show-error --output /dev/null --write-out "%{http_code}"
      --max-time ($status_program.timeout | into string)
      --request $check.method ...$certificates $url]
    --subject $subject)
    | into int
  if $code == $check.status {
    null
  } else {
    $"($url) answered ($code) and not ($check.status)"
  }
}

# Null when the copy answers what its check expects to what it sends, or what
# went wrong
#
# NOTE: like the proxy, it sends every packet at once and then looks for the
# expected answers in order; socat waits that long for the answer after it
# sent everything
def status-tcp [subject: string, check: record, tls: any]: nothing -> any {
  let target = $"($check.host):($check.port)"
  let timeout = $status_program.timeout | into string
  let address = if $check.tls {
    (
      $"OPENSSL:($target),verify=1,cafile=($tls.ca)"
      + $",cert=($tls.public),key=($tls.private)"
    )
  } else {
    $"TCP:($target)"
  }
  let answer = (toh-cli external execute "status-check-tcp"
    $"Checking ($check.backend) at ($target)"
    [socat -T $timeout -t $timeout - $"($address),connect-timeout=($timeout)"]
    --subject $subject
    --stdin $check.send
    --settings { timeout: ($status_program.timeout * 2) })

  mut rest = $answer
  for expected in $check.expect {
    let index = $rest | str index-of $expected
    if $index < 0 {
      return $"($target) did not answer ($expected)"
    }
    $rest = $rest | str substring ($index + ($expected | str length))..
  }
  null
}

# The alerts that fire and are not silenced, or null for a cluster without
# alerts; when the alerts do not answer, it says so instead of failing, since
# the rest of the status matters most then
def status-alerts [ca: any]: nothing -> any {
  if $status_program.alerts == null {
    return null
  }

  let url = (
    $"($status_program.alerts)/api/v2/alerts"
    + "?active=true&silenced=false&inhibited=false"
  )
  try {
    let firing = (toh-cli external execute "status-alerts"
      "Listing the alerts that fire"
      [curl --silent --show-error --fail-with-body
        --max-time ($status_program.timeout | into string)
        --cacert $ca $url])
      | from json
      | each { |alert|
          {
            name: $alert.labels.alertname
            severity: ($alert.labels.severity? | default null)
            instance: ($alert.labels.instance? | default null)
            summary: ($alert.annotations.summary? | default null)
            since: $alert.startsAt
          }
        }
    { firing: $firing, problem: null }
  } catch { |error|
    toh-cli stop-on-interrupt $error
    { firing: [], problem: $error.msg }
  }
}
