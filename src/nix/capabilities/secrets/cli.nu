use toh-cli

# Make the secrets of the deployment that are missing, and the ones that ran
# out, with cryl. It runs in a checkout of the repository of the deployment
# and writes the sops files there, for a person to review and commit. Run it
# in that checkout.
def "main secrets generate" [
  ...specifications: string # The cryl specifications of the flake, in order
] {
  toh-cli action {
    let checkout = secrets-checkout
    let flake = $"git+file://($checkout)"
    let names = if ($specifications | is-empty) {
      [default]
    } else {
      $specifications
    }
    let arguments = secrets-cryl-arguments $flake $checkout

    for name in $names {
      let specification = (secrets-evaluate
        $"Reading the cryl specification ($name)"
        $flake $"cryl.rendered.($name)")

      toh-cli change $"Generating the secrets of ($name)" {
        (toh-cli external execute "secrets-cryl" $"Running cryl on ($name)"
          [cryl stdin json ...$arguments]
          --subject $name
          --stdin $specification
          --environment { out: $checkout }
          --secret)
          | ignore
        (toh-cli output "secrets-generate"
          { checkout: $checkout, specification: $name }
          --subject $name)
      }
    }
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

def secrets-checkout []: nothing -> string {
  try {
    (toh-cli external execute "secrets-checkout"
      "Finding the checkout of the deployment"
      [git rev-parse --show-toplevel])
      | str trim
  } catch {|error|
    toh-cli stop-on-interrupt $error
    error make {
      msg: "Run this in a checkout of the repository of the deployment"
    }
  }
}

# The arguments cryl gets from the flake, the same that the packages of cryl's
# flake module give it, with `out` set to the checkout
def secrets-cryl-arguments [
  flake: string
  checkout: string
]: nothing -> list<string> {
  let sandboxed = (secrets-evaluate
    "Reading whether cryl runs sandboxed" $flake "cryl.sandboxed")
    | from json
  let extra = (secrets-evaluate
    "Reading the arguments of cryl" $flake "cryl.extraArgs")
    | from json
  let sandbox = if $sandboxed {
    let more = (secrets-evaluate
      "Reading the arguments of the sandbox of cryl" $flake "cryl.sandboxArgs")
      | from json
    [--binds $checkout --env out ...$more]
  } else {
    [--nosandbox]
  }

  [--envsubst ...$sandbox ...$extra]
}

# NOTE: the flake is a git+file one, so that the files git ignores, like a key
# of a person, stay out of the store, and the lock file stays as it is, so that
# only the person changes it; the subject of an evaluation is its attribute
def secrets-evaluate [
  what: string
  flake: string
  attribute: string
]: nothing -> string {
  (toh-cli external execute "secrets-evaluate" $what
    [nix --extra-experimental-features "nix-command flakes"
      eval --json --no-write-lock-file $"($flake)#($attribute)"]
    --subject $attribute)
}
