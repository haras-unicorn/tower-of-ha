use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let oidc_capability = r#'{{{TOH_CLI_OIDC}}}'# | from json

# Show whether the OIDC provider of the cluster answers with the discovery
# document of its issuer, where its endpoints are, and which apps are its
# clients, with where it may send their people back to
def "main oidc" [] {
  toh-cli action {
    let issuer = $oidc_capability.issuer | str trim --right --char "/"
    let authority = (toh-cli external secret-file "oidc-authority"
      $oidc_capability.authority)
    let discovery = try {
      let document = (toh-cli external execute "oidc-discovery"
        $"Reading the discovery document of ($issuer)"
        [curl --silent --show-error --fail-with-body --cacert $authority
          $"($issuer)/.well-known/openid-configuration"])
        | from json
      let advertised = $document.issuer? | default "" | str trim --right --char "/"
      {
        problem: (if $advertised == $issuer {
          null
        } else {
          $"it names the issuer ($advertised)"
        })
        authorization: $document.authorization_endpoint?
        token: $document.token_endpoint?
        userinfo: $document.userinfo_endpoint?
      }
    } catch {|error|
      toh-cli stop-on-interrupt $error
      { problem: $error.msg, authorization: null, token: null, userinfo: null }
    }
    let clients = $oidc_capability.clients
      | items {|name, redirects| { name: $name, redirects: $redirects } }
    (toh-cli output "oidc"
      ({ issuer: $issuer, clients: $clients } | merge $discovery))
  }
}
