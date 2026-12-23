use toh-cli

# Copy every secret of the sops files of the deployment into the secret store
# of the secrets capability, where the CLI and the machines read them: the file
# of the cluster into its folder and the file of every machine into the folder
# of that machine. The folders of the machines that the cluster no longer has
# are deleted, with every version of them. Run it in a checkout of the
# repository of the deployment. The master age key, which opens every sops
# file, comes from `--master-key-path`, then from the environment variable
# TOH_CLI_MASTER_KEY_VALUE, then from the file that TOH_CLI_MASTER_KEY_PATH
# names.
def "main secrets publish" [
  --master-key-path: string # The file of the master age key
] {
  toh-cli action {
    let publish = r#'{{{TOH_CLI_SECRETS_PUBLISH}}}'# | from json
    let store = toh-cli secret-store
    # NOTE: the part of `toh secrets generate`, which every machine of a
    # cluster has, finds the checkout
    let checkout = secrets-checkout
    let key = publish-master-key $master_key_path

    let files = (
      [{ folder: $store.cluster, file: $publish.files.cluster }]
      ++ ($publish.files.machines
        | items { |machine, file|
            { folder: $"($store.machines)/($machine)", file: $file }
          })
    )
    let published = $files | each { |entry|
      $entry | insert secrets (publish-decrypt $checkout $entry.file $key)
    }
    let machines = $publish.files.machines | columns
    let gone = publish-machines $store | where { |machine|
      $machine not-in $machines
    }

    let hostname = (toh-cli external execute "publish-hostname"
      "Reading the name of this machine" [uname --nodename])
      | str trim
    let deleting = if ($gone | is-empty) {
      ""
    } else {
      (", and deleting the secrets of " + ($gone | str join ", ")
        + ", which the cluster no longer has")
    }

    let what = $"Publishing the secrets of ($checkout) to the secret store"
    toh-cli change $"($what)($deleting)" {
      for entry in $published {
        (toh-cli external execute "publish-write"
          $"Writing ($entry.file) to ($entry.folder) of the secret store"
          [bao kv put $"-mount=($store.mount)" $entry.folder -]
          --subject $entry.folder
          --environment (toh-cli secret-store-environment)
          --stdin ($entry.secrets | to json))
          | ignore
        (toh-cli output "secrets-publish"
          {
            file: $entry.file
            folder: $entry.folder
            keys: ($entry.secrets | columns | length)
          }
          --subject $entry.folder)
      }

      for machine in $gone {
        let folder = $"($store.machines)/($machine)"
        (toh-cli external execute "publish-delete"
          $"Deleting ($folder) of the secret store, with every version"
          [bao kv metadata delete $"-mount=($store.mount)" $folder]
          --subject $machine
          --environment (toh-cli secret-store-environment))
          | ignore
        (toh-cli output "secrets-unpublish"
          { machine: $machine, folder: $folder }
          --subject $machine)
      }
    } --destructive $hostname
  }
}

# Log in to the secret store of the cluster with your account of LDAP. This
# device keeps the token it gives back, for the commands after it, until the
# token runs out.
def "main login" [
  --user: string # Your name in LDAP, by default the name you are logged in as
] {
  toh-cli action {
    let address = toh-cli secret-store-address
    let user = (toh-cli ask "your name in LDAP"
      --value ($user | default $env.USER?))
    if ($user | str contains "/") {
      error make { msg: $"There is no name in LDAP like ($user)" }
    }
    let password = (toh-cli ask-secret $"the password of ($user)"
      TOH_CLI_LOGIN_PASSWORD)

    let answer = (toh-cli external execute "login-ldap"
      $"Logging in to the secret store as ($user)"
      [curl --silent --show-error --fail-with-body --json "@-"
        $"($address)/v1/auth/ldap/login/($user | url encode)"]
      --stdin ({ password: $password } | to json)
      --secret)
    # NOTE: the error of a parse shows the text it could not parse, which
    # holds the token, so it gets an error of its own
    let login = try {
      $answer | from json | get auth
    } catch {|error|
      toh-cli stop-on-interrupt $error
      error make { msg: "The secret store answered the login with no token" }
    }

    toh-cli change "Keeping the token on this device" {
      (toh-cli external execute "login-token" "Handing the token to bao"
        [bao login -no-print -]
        --environment { BAO_ADDR: $address }
        --stdin $login.client_token)
        | ignore
      let lasts = $login.lease_duration | into duration --unit sec
      (toh-cli output "login"
        { user: $user, policies: $login.policies, expires: ((date now) + $lasts) }
        --subject $user)
    }
  }
}

# NOTE: a key given as an argument would be on the command line, where every
# process of the machine can read it, so only its path is an argument
def --env publish-master-key [path: any]: nothing -> string {
  let path = $path | default (
    if $env.TOH_CLI_MASTER_KEY_VALUE? == null {
      $env.TOH_CLI_MASTER_KEY_PATH?
    }
  )
  if $path == null {
    return (toh-cli ask-secret "the master age key" TOH_CLI_MASTER_KEY_VALUE)
  }
  toh-cli external read-secret "publish-master-key" $path
}

def publish-decrypt [
  checkout: string
  file: string
  key: string
]: nothing -> record {
  let decrypted = (toh-cli external execute "publish-decrypt"
    $"Decrypting ($file)"
    [sops decrypt --output-type json ($checkout | path join $file)]
    --subject $file
    --environment { SOPS_AGE_KEY: $key }
    --secret)
  # NOTE: the error of a parse shows the text it could not parse, which holds
  # the secrets, so it gets an error of its own
  try {
    $decrypted | from json
  } catch {|error|
    toh-cli stop-on-interrupt $error
    error make { msg: $"sops decrypted ($file) into no JSON" }
  }
}

# The machines that have a folder in the secret store, none when nothing was
# published yet, which the API of Vault answers like a folder it does not have
def publish-machines [store: record]: nothing -> list<string> {
  let listed = (toh-cli external execute "publish-machines"
    "Listing the machines that have secrets in the secret store"
    [bao kv list "-format=json" $"-mount=($store.mount)" $store.machines]
    --environment (toh-cli secret-store-environment)
    --complete)
  if $listed.exit_code == 0 {
    $listed.stdout
      | from json
      | where { |name| not ($name | str ends-with "/") }
  } else if ($listed.stderr | str contains "No value found") {
    []
  } else {
    error make {
      msg: (
        "Listing the machines that have secrets in the secret store failed: "
        + ($listed.stderr | str trim)
      )
    }
  }
}
