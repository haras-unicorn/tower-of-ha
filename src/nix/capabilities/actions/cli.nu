use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let actions_capability = r#'{{{TOH_CLI_ACTIONS}}}'# | from json

# Show the latest runs of the actions of a repository, which the git service
# keeps, as one of its users, who sees the repositories it may read
def "main actions" [
  --user: string # The user to ask as
  --repository: string # The repository, like forgejo/website
  --limit: int = 10 # How many of the latest runs to show
] {
  toh-cli action {
    let logins = $actions_capability.logins
    let user = toh-cli pick "git user" ($logins | columns) --value $user
    let password = (toh-cli external secret "actions-password"
      ($logins | get $user | get password))
    let authority = (toh-cli external secret-file "actions-authority"
      $actions_capability.authority)
    let login = actions-login $user $password

    let repositories = (toh-cli external execute "actions-repositories"
      $"Listing the repositories of ($user)"
      (actions-request $authority "/api/v1/user/repos")
      --subject $user --stdin $login)
      | from json
      | each {|repository| $repository.full_name }
    let repository = (toh-cli pick "repository" $repositories
      --value $repository)

    let path = $"/api/v1/repos/($repository)/actions/tasks?limit=($limit)"
    let runs = (toh-cli external execute "actions-runs"
      $"Listing the runs of ($repository)"
      (actions-request $authority $path)
      --subject $repository --stdin $login)
      | from json
      | get -o workflow_runs
      | default []
      | each {|run|
          {
            number: $run.run_number?
            workflow: $run.name?
            title: $run.display_title?
            branch: $run.head_branch?
            event: $run.event?
            status: $run.status?
            queued: $run.created_at?
          }
        }
    (toh-cli output "actions-runs" { repository: $repository, runs: $runs }
      --subject $repository)
  }
}

# The login of a request, which curl reads as its config from stdin, so that
# the password is on no command line
def actions-login [user: string, password: string]: nothing -> string {
  $"user = \"($user):($password)\"\n"
}

def actions-request [authority: string, path: string]: nothing -> list<string> {
  [curl --silent --show-error --fail-with-body --config - --cacert $authority
    $"($actions_capability.url)($path)"]
}
