use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let alerts_chat_capability = r#'{{{TOH_CLI_ALERTS_CHAT}}}'# | from json

# Show where the alerts go into the chat, and who is invited to get them
def "main alerts-chat" [] {
  toh-cli action {
    (toh-cli output "alerts-chat" {
      url: $alerts_chat_capability.url
      invite: $alerts_chat_capability.invite
    })
  }
}

# Send a test alert into the chat, the way the alerts send theirs, to see that
# it arrives in the room of the alerts
def "main alerts-chat test" [] {
  toh-cli action {
    let url = $alerts_chat_capability.url
    let authority = (toh-cli external secret-file "alerts-chat-authority"
      $alerts_chat_capability.authority)
    let now = date now | format date "%+"
    let alert = {
      status: "firing"
      labels: { alertname: "TohCliTest", severity: "warning" }
      annotations: { summary: "A test alert from the toh CLI" }
      startsAt: $now
      endsAt: "0001-01-01T00:00:00Z"
      generatorURL: ""
      fingerprint: "toh-cli-test"
    }
    let webhook = {
      version: "4"
      groupKey: "toh-cli-test"
      truncatedAlerts: 0
      status: "firing"
      receiver: "toh-cli"
      groupLabels: { alertname: "TohCliTest" }
      commonLabels: $alert.labels
      commonAnnotations: $alert.annotations
      externalURL: ""
      alerts: [$alert]
    }

    let what = "Sending a test alert into the chat"
    toh-cli change $what {
      (toh-cli external execute "alerts-chat-test" $what
        [curl --silent --show-error --fail-with-body --cacert $authority
          --json @- $url]
        --stdin ($webhook | to json))
        | ignore
      (toh-cli output "alerts-chat-test"
        { alert: $alert.labels.alertname, invite: $alerts_chat_capability.invite })
    }
  }
}
