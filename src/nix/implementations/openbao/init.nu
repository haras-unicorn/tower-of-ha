use toh *

let sops_file = r#'{{{TOH_OPENBAO_SOPS_FILE}}}'#
let machine_acl_template = r#'{{{TOH_OPENBAO_MACHINE_ACL_TEMPLATE_FILE}}}'#
let admin_acl = r#'{{{TOH_OPENBAO_ADMIN_ACL_FILE}}}'#
let address = r#'{{{TOH_OPENBAO_ADDRESS}}}'#
let machine_name = r#'{{{TOH_OPENBAO_MACHINE_NAME}}}'#
let machine_passwords = r#'{{{TOH_OPENBAO_MACHINE_PASSWORDS}}}'# | from json
let admin_password = r#'{{{TOH_OPENBAO_ADMIN_PASSWORD}}}'#
let saved_root_path = r#'{{{TOH_OPENBAO_ROOT_FAIL_PATH}}}'#
let machines_key = r#'{{{TOH_OPENBAO_MACHINES_KEY}}}'#
let root_key = r#'{{{TOH_OPENBAO_ROOT_KEY}}}'#
let keys_mount = r#'{{{TOH_OPENBAO_KEYS_MOUNT}}}'#
let age_key_path = r#'{{{TOH_OPENBAO_AGE_KEY_PATH}}}'#
let retries = r#'{{{TOH_OPENBAO_RETRIES}}}'# | from json
let ldap = r#'{{{TOH_OPENBAO_LDAP}}}'# | from json

def "main" [] {
  let root = root
  if $root != null {
    set up $root
    revoke $root.root_token
    forget root
  }

  if $ldap != null {
    let admin = admin login
    set up ldap $admin
    revoke self $admin
  }

  let secrets = decrypt sops
  let token = login
  upload $token $"($machines_key)/($machine_name)" $secrets
}

# The root token and recovery keys of OpenBao when this machine sets it up:
# from a fresh init, which saves them before anything else, or from an
# earlier run that stopped halfway; null when there is nothing to set up
def root [] {
  let fresh = initialize
  if $fresh != null {
    $fresh | to json | save -f $saved_root_path
    chmod 400 $saved_root_path
    return $fresh
  }

  if not ($saved_root_path | path exists) {
    return null
  }

  let saved = open --raw $saved_root_path | from json
  let lookup = retry "Looking up the saved root token" $retries {
    bao-run $saved.root_token token lookup
  } --until { |output|
    (
      $output.exit_code == 0
      or ($output.stderr | str contains "permission denied")
    )
  }

  if $lookup.exit_code != 0 {
    print "The saved root token is revoked, so the setup was done"
    forget root
    return null
  }

  print "Resuming the setup with the saved root token"
  $saved
}

# Every step is done again when a run resumes, so each one does nothing when
# it finds its work done
def "set up" [root: record] {
  let token = $root.root_token
  enable kv $token
  upload $token $root_key $root
  enable userpass $token
  let accessor = userpass accessor $token

  let policies = [
    {
      name: machine
      value: (
        open --raw $machine_acl_template
          | str replace --all "<USERPASS_ACCESSOR>" $accessor
      )
    }
    { name: admin value: (open --raw $admin_acl) }
  ]
  for policy in $policies {
    create policy $token $policy.name $policy.value
  }

  let users = (
    $machine_passwords
      | transpose name password
      | insert policy machine
      | append { name: admin password: $admin_password policy: admin }
  )
  for user in $users {
    create user $token $user.name (open --raw $user.password) $user.policy
  }
}

def "forget root" [] {
  if ($saved_root_path | path exists) {
    print $"Shredding the saved root token in '($saved_root_path)'..."
    shred -zu $saved_root_path
  }
}

# Initializes OpenBao and returns its root token and recovery keys, or null
# when it is initialized already
def initialize [] {
  let output = retry $"Initializing OpenBao at ($address)" $retries {
    # NOTE: bao looks for its token helper under the home directory and
    # fails without one, and systemd sets no HOME for a service of root
    with-env { BAO_ADDR: $address BAO_TOKEN: null HOME: "/root" } {
      (timeout $"($retries.timeout)s" bao operator init -format=json) | complete
    }
  } --until { |output|
    (
      $output.exit_code == 0
      or ($output.stderr | str contains "Vault is already initialized")
    )
  }

  if $output.exit_code == 0 {
    $output.stdout | from json
  } else {
    print "OpenBao is initialized already"
    null
  }
}

def "enable kv" [token: string] {
  retry "Enabling the KV store" $retries {
    bao-run $token secrets enable $"-path=($keys_mount)" kv-v2
  } --until { |output| enabled $output } | ignore
}

def upload [token: string, path: string, data: record] {
  retry $"Uploading ($path)" $retries {
    $data | to json | bao-run $token kv put $"-mount=($keys_mount)" $path -
  } | ignore
}

def "enable userpass" [token: string] {
  retry "Enabling the userpass login" $retries {
    bao-run $token auth enable userpass
  } --until { |output| enabled $output } | ignore
}

# Whether a run of `bao ... enable` enabled something, or found it enabled
def enabled [output: record] {
  (
    $output.exit_code == 0
    or ($output.stderr | str contains "path is already in use")
  )
}

# NOTE: every run sets the LDAP login again, so that it follows the config,
# like a new password of the user it binds as
def "set up ldap" [token: string] {
  # NOTE: the LDAP login is a plugin, and the latest version follows the
  # plugin when it is updated, where a fixed one would stay as it was
  retry "Enabling the LDAP login" $retries {
    bao-run $token auth enable -plugin-version=latest ldap
  } --until { |output| enabled $output } | ignore

  let settings = {
    url: $ldap.url
    certificate: (open --raw $ldap.certificatePath)
    insecure_tls: false
    starttls: false
    binddn: $ldap.bindDn
    bindpass: (open --raw $ldap.bindPasswordPath)
    deny_null_bind: true
    userdn: $ldap.usersDn
    userattr: $ldap.usernameAttribute
    groupdn: $ldap.groupsDn
    groupattr: $ldap.groupNameAttribute
    groupfilter: $ldap.groupFilter
    token_ttl: $ldap.tokenTtl
    token_max_ttl: $ldap.tokenMaxTtl
  }
  retry "Configuring the LDAP login" $retries {
    $settings | to json | bao-run $token write auth/ldap/config -
  } | ignore

  retry $"Giving the members of ($ldap.group) the admin policy" $retries {
    { policies: admin }
      | to json
      | bao-run $token write $"auth/ldap/groups/($ldap.group)" -
  } | ignore
}

# NOTE: the password goes in on stdin, so that no command line holds it
def "admin login" [] {
  let output = retry "Logging into OpenBao as the admin" $retries {
    { password: (open --raw $admin_password) }
      | to json
      | bao-run null write -field=token auth/userpass/login/admin -
  }
  $output.stdout | str trim
}

def "revoke self" [token: string] {
  retry "Revoking the token" $retries {
    bao-run $token token revoke -self
  } | ignore
}

def "userpass accessor" [token: string] {
  let output = retry "Fetching the accessor of the userpass login" $retries {
    bao-run $token read -field=accessor sys/mounts/auth/userpass
  }
  $output.stdout | str trim
}

def "create policy" [token: string, name: string, policy: string] {
  retry $"Creating the policy ($name)" $retries {
    $policy | bao-run $token policy write $name -
  } | ignore
}

def "create user" [
  token: string
  name: string
  password: string
  policy: string
] {
  retry $"Creating the user ($name)" $retries {
    (bao-run $token
      write $"auth/userpass/users/($name)"
      $"password=($password)"
      $"policies=($policy)")
  } | ignore
}

def revoke [token: string] {
  retry "Revoking the root token" $retries {
    bao-run $token token revoke $token
  } | ignore
}

def "decrypt sops" [] {
  print $"Decrypting the sops file with the age key '($age_key_path)'..."
  let output = with-env { SOPS_AGE_KEY_FILE: $age_key_path } {
    sops decrypt --output-type json $sops_file | complete
  }

  if $output.exit_code != 0 {
    error make { msg: $"Failed to decrypt the sops file:\n($output.stderr)" }
  }

  $output.stdout | from json
}

def login [] {
  let output = retry "Logging into OpenBao" $retries {
    (bao-run null
      login
      -token-only
      -method=userpass
      $"username=($machine_name)"
      $"password=(open --raw ($machine_passwords | get $machine_name))")
  }
  $output.stdout | str trim
}

# One try of a bao command with the token, or none when it is null, and what
# comes in as its input
#
# NOTE: without a token, bao looks for its token helper under the home
# directory and fails without one, and systemd sets no HOME for a service of
# root
def --wrapped bao-run [token: any, ...arguments] {
  let input = $in
  with-env { BAO_ADDR: $address BAO_TOKEN: $token HOME: "/root" } {
    $input | timeout $"($retries.timeout)s" bao ...$arguments | complete
  }
}
