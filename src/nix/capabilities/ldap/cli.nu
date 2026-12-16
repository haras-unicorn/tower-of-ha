use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let ldap_capability = r#'{{{TOH_CLI_LDAP}}}'# | from json

# Search the LDAP directory of the cluster, bound as one of its users
def --wrapped "main ldap search" [
  --user: string # The user to bind as
  ...arguments: string # What ldapsearch takes, like the filter `(uid=alice)`
] {
  toh-cli action {
    let bind = ldap-bind $user
    let base = if "-b" in $arguments {
      []
    } else {
      [-b $ldap_capability.baseDistinguishedName]
    }

    let printed = (toh-cli external execute "ldap-search"
      "Searching the directory"
      [ldapsearch -LLL ...$bind ...$base ...$arguments])
    (toh-cli output "ldap-search" { what: "ldapsearch", output: $printed }
      --pipe output)
  }
}

# Add a person to the LDAP directory of the cluster. Their password comes from
# TOH_CLI_LDAP_PASSWORD, or is typed in.
def "main ldap user add" [
  name?: string # Their name to log in with, asked for when missing
  email?: string # Their email address, asked for when missing
  --user: string # The user to bind as, who may add others
  --display-name: string # The name others see, by default their name
  --uid-number: int # Their number of a POSIX user
  --gid-number: int # The number of their POSIX group
  --home-directory: string # Their home directory
  --unix-shell: string # Their login shell
] {
  toh-cli action {
    let name = toh-cli ask "their name to log in with" --value $name
    let email = toh-cli ask $"the email address of ($name)" --value $email
    let password = (
      toh-cli ask-secret $"the password of ($name)" TOH_CLI_LDAP_PASSWORD
    )
    let bind = ldap-bind $user
    let names = $ldap_capability
    let dn = ldap-user-dn $name
    let attributes = {
      objectClass: $names.userObjectClass
      ($names.usernameAttribute): $name
      ($names.mailAttribute): $email
      ($names.displayNameAttribute): ($display_name | default $name)
      ($names.userUidNumber): $uid_number
      ($names.userGidNumber): $gid_number
      ($names.userHomeDirectory): $home_directory
      ($names.userShell): $unix_shell
    }

    let entry = [
      (ldif-line dn $dn)
      ...($attributes
        | transpose name value
        | where value != null
        | each { |attribute| ldif-line $attribute.name $attribute.value })
    ]
    let modification = [
      (ldif-line dn $dn)
      "changetype: modify"
      "replace: userPassword"
      (ldif-line userPassword $password)
      "-"
    ]

    toh-cli change $"Adding the user ($name)" {
      (toh-cli external execute "ldap-user-add" $"Adding ($name)"
        [ldapadd ...$bind] --subject $name --stdin ($entry | str join "\n")
        | ignore)
    }
    toh-cli change $"Setting the password of ($name)" {
      (toh-cli external execute "ldap-user-password"
        $"Setting the password of ($name)"
        [ldapmodify ...$bind] --subject $name
        --stdin ($modification | str join "\n")
        | ignore)
      (toh-cli output "ldap-user-add" { name: $name, email: $email }
        --subject $name)
    }
  }
}

# The arguments of an OpenLDAP client that bind as the user
def --env ldap-bind [user?: string] {
  let logins = $ldap_capability.logins
  let user = toh-cli pick "ldap user" ($logins | columns) --value $user
  let login = $logins | get $user
  let password = toh-cli external secret-file "ldap-password" $login.password
  [-H $ldap_capability.url -x -D $login.distinguishedName -y $password]
}

def ldap-user-dn [name: string] {
  let names = $ldap_capability
  [
    $"($names.usernameAttribute)=($name | ldap-escape)"
    $names.additionalUsersDn
    $names.baseDistinguishedName
  ]
    | compact
    | str join ","
}

# NOTE: every value is in base64, so that no value can end the line it is on
# and add lines of its own, and no value needs the rules of LDIF for which
# values are plain
def ldif-line [name: string, value: any] {
  $"($name):: ($value | into string | encode base64)"
}

def ldap-escape [] {
  $in
    | str replace --all --regex '([\\,+"<>;=])' '\$1'
    | str replace --regex '^([ #])' '\$1'
    | str replace --regex ' $' '\ '
}
