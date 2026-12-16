use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let share_capability = r#'{{{TOH_CLI_SHARE}}}'# | from json

# Run smbclient against the file share of one of the users of the cluster,
# logged in as that user, like `toh share --user forgejo ls`; without
# arguments, it opens a session of smbclient
#
# NOTE: smbclient reads the password from PASSWD, so it is on no command line
def --wrapped "main share" [
  --user: string # The user whose share to open
  ...arguments: string # What smbclient runs, like `ls` or `get notes.txt`
] {
  toh-cli action {
    let logins = $share_capability.logins
    let user = toh-cli pick "share user" ($logins | columns) --value $user
    let login = $logins | get $user
    let password = toh-cli external secret "share-password" $login.password

    let command = [
      smbclient
      $"//($share_capability.host)/($login.share)"
      "-p" ($share_capability.port | into string)
      "-U" $user
    ]

    if ($arguments | is-empty) {
      (toh-cli external interact "share-session"
        $"Opening a session of smbclient on the share of ($user)" $command
        --subject $user
        --environment { PASSWD: $password })
    } else {
      let printed = (toh-cli external execute "share-command"
        $"Running smbclient on the share of ($user)"
        [...$command "-c" ($arguments | str join " ")]
        --subject $user
        --environment { PASSWD: $password })
      (toh-cli output "share-command"
        { what: $"smbclient on the share of ($user)", output: $printed }
        --subject $user --pipe output)
    }
  }
}
