use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let git_capability = r#'{{{TOH_CLI_GIT}}}'# | from json

# Run git against the git service of the cluster, logged in as one of its
# users, like `toh git --user forgejo clone <url>`; git asks for the login only
# at the URL of the service, and checks it with the CA of the cluster
#
# NOTE: `credential.helper=` drops every helper of the person's own config, and
# the one after it hands git the password from the environment, so it is on no
# command line
def --wrapped "main git" [
  --user: string # The user to log in as
  ...arguments: string # What git runs, like `clone <url>`
] {
  toh-cli action {
    if ($arguments | is-empty) {
      error make { msg: "Pass git a command, like clone <url>" }
    }
    let logins = $git_capability.logins
    let user = toh-cli pick "git user" ($logins | columns) --value $user
    let password = (toh-cli external secret "git-password"
      ($logins | get $user | get password))
    let authority = (toh-cli external secret-file "git-authority"
      $git_capability.authority)
    let url = $git_capability.url
    let helper = (
      $"!f\() { test \"$1\" = get && echo username=($user)"
      + ' && echo "password=$TOH_CLI_GIT_PASSWORD"; }; f'
    )

    let printed = (toh-cli external execute "git-command"
      $"Running git as ($user)"
      [git
        -c "credential.helper="
        -c $"credential.($url).helper=($helper)"
        -c $"http.($url)/.sslCAInfo=($authority)"
        ...$arguments]
      --subject $user
      --environment {
        TOH_CLI_GIT_PASSWORD: $password
        GIT_TERMINAL_PROMPT: "0"
      })
    (toh-cli output "git-command"
      { what: $"git as ($user)", output: $printed }
      --subject $user --pipe output)
  }
}
