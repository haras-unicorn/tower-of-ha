# Sets the password of a user in LLDAP like lldap_set_password, which the
# bootstrap script of LLDAP runs for every user on every run, but only when it
# is not their password already: LLDAP closes the LDAP connections of a user
# whose password changes, like those of SSSD on every machine.
def main [
  --base-url: string # The URL of the HTTP API of LLDAP
  --token: string # The token of the admin
  --username: string # The user whose password it is
] {
  let login = { username: $username, password: $env.LLDAP_USER_PASSWORD }
  let response = (
    http post --allow-errors --full --content-type application/json
      $"($base_url)/auth/simple/login" $login
  )
  if $response.status == 200 {
    print $"The password of ($username) is set already"
    return
  }

  ^lldap_set_password --base-url $base_url --token $token --username $username
}
