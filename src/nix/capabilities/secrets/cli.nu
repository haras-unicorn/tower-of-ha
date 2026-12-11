use toh-cli

# Make the secrets of the deployment that are missing, and renew the ones
# marked to renew, with cryl. It runs in a checkout of the repository of the
# deployment and writes the sops files there, for a person to review and
# commit. Run it in that checkout.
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
        $flake $"cryl.specifications.($name)")

      toh-cli change $"Generating the secrets of ($name)" {
        (toh-cli execute $"Running cryl on ($name)"
          [cryl stdin json ...$arguments]
          --stdin $specification
          --environment { out: $checkout }
          --secret)
      } | ignore
    }

    { checkout: $checkout, specifications: $names }
  }
}

def secrets-checkout []: nothing -> string {
  try {
    (toh-cli execute "Finding the checkout of the deployment"
      [git rev-parse --show-toplevel])
      | str trim
  } catch {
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
    [--binds $checkout --env out]
  } else {
    [--nosandbox]
  }

  [--envsubst ...$sandbox ...$extra]
}

# NOTE: the flake is a git+file one, so that the files git ignores, like a key
# of a person, stay out of the store, and the lock file stays as it is, so that
# only the person changes it
def secrets-evaluate [
  what: string
  flake: string
  attribute: string
]: nothing -> string {
  (toh-cli execute $what
    [nix --extra-experimental-features "nix-command flakes"
      eval --json --no-write-lock-file $"($flake)#($attribute)"])
}
