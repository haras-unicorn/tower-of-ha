use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let leasing_capability = r#'{{{TOH_CLI_LEASING}}}'# | from json

# Show which machine holds the lease of every app that runs on only one machine
# at a time: the one whose systemd runs every service of the app
def "main leasing" [] {
  toh-cli action {
    let running = $leasing_capability.machines
      | items {|name, machine| leasing-running ($machine | merge { name: $name }) }
    for app in ($leasing_capability.apps | transpose name app) {
      let asked = $running | where {|machine| $machine.name in $app.app.machines }
      let holders = $asked
        | where {|machine| leasing-runs $machine $app.app.services }
        | each {|machine| $machine.name }
      (toh-cli output "leasing-app" {
        app: $app.name
        services: $app.app.services
        holders: $holders
        held: (($holders | length) == 1)
        free: ($holders | is-empty)
        unasked: ($asked | where problem != null | each {|machine|
          { machine: $machine.name, problem: $machine.problem }
        })
      } --subject $app.name)
    }
  }
}

def leasing-runs [machine: record, services: list<string>]: nothing -> bool {
  (
    $machine.problem == null
      and ($services | all {|service| $service in $machine.active })
  )
}

# The services of the apps of a machine that systemd runs there, or what went
# wrong when the machine does not answer
#
# NOTE: is-active exits with an error when a unit is not active, which is what
# it reports, so the script ends with true
def leasing-running [machine: record]: nothing -> record {
  let services = $leasing_capability.apps
    | values
    | where {|app| $machine.name in $app.machines }
    | each {|app| $app.services }
    | flatten
    | uniq
  let units = $services | each {|service| $"($service).service" }
  let timeout = $leasing_capability.timeout
  try {
    let states = (toh-cli external remote "leasing-services"
      $"Asking systemd on ($machine.name)"
      $machine $leasing_capability.port
      [sh -c $"systemctl is-active ($units | str join ' '); true"]
      --options [$"ConnectTimeout=($timeout)"]
      --settings { timeout: ($timeout * 2) })
      | lines
    let active = $services
      | enumerate
      | where {|service| ($states | get -o $service.index) == "active" }
      | each {|service| $service.item }
    { name: $machine.name, active: $active, problem: null }
  } catch {|error|
    toh-cli stop-on-interrupt $error
    { name: $machine.name, active: [], problem: $error.msg }
  }
}
