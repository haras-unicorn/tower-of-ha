use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let webchat_capability = r#'{{{TOH_CLI_WEBCHAT}}}'# | from json

# Show where people open the web client of the chat, and whether it answers
# there
def "main webchat" [] {
  toh-cli action {
    let url = $webchat_capability.url
    let authority = (toh-cli external secret-file "webchat-authority"
      $webchat_capability.authority)
    let problem = try {
      let code = (toh-cli external execute "webchat-check"
        $"Opening ($url)"
        [curl --silent --show-error --output /dev/null
          --write-out "%{http_code}" --cacert $authority $url])
        | into int
      if $code == 200 { null } else { $"it answered ($code) and not 200" }
    } catch {|error|
      toh-cli stop-on-interrupt $error
      $error.msg
    }
    toh-cli output "webchat" { url: $url, problem: $problem }
  }
}
