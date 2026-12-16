use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let deploy_program = r#'{{{TOH_CLI_DEPLOY}}}'# | from json

# Deploy the system of a machine from the flake of the deployment: put its age
# key on it first, so that it decrypts its secrets, then build its system, sign
# it, copy it there and switch to it
def "main deploy" [
  --machine: string # The machine to deploy, picked when missing
  --flake: string # The flake of the deployment, the one of the CLI by default
] {
  toh-cli action {
    let machine = deploy-machine $machine
    let flake = $flake | default $deploy_program.flake
    let keys = $deploy_program.keys
    let password = (toh-cli external secret "deploy-password" $keys.password
      --machine $machine.name)
    let age_key = (toh-cli external secret "deploy-age-key" $keys.age
      --machine $machine.name)

    toh-cli change $"Putting the age key on ($machine.name)" {
      (deploy-as-root $machine $password
        'install -d -m 700 "$(dirname "$1")" && install -m 400 /dev/stdin "$1"'
        [$machine.ageKeyPath]
        --input $age_key)
    } | ignore

    let system = toh-cli change $"Building the system of ($machine.name)" {
      (deploy-build $flake "system"
        $"nixosConfigurations.($machine.configuration).config.system.build.toplevel")
    }

    toh-cli change $"Signing the system of ($machine.name)" {
      let key = toh-cli external secret-file "deploy-signing-key" $keys.signing
      (toh-cli external execute "deploy-sign" "Signing the system"
        [nix ...(deploy-nix-features) store sign --key-file $key --recursive
          $system]
        --subject $machine.name)
    } | ignore

    toh-cli change $"Copying the system to ($machine.name)" {
      (toh-cli external execute "deploy-copy"
        $"Copying the system to ($machine.name)"
        [nix ...(deploy-nix-features) copy
          --to $"ssh-ng://(toh-cli ssh-login $machine)" $system]
        --subject $machine.name
        --environment {
          NIX_SSHOPTS: (toh-cli ssh-options $deploy_program.port | str join " ")
        })
    } | ignore

    toh-cli change $"Switching ($machine.name) to its new system" {
      (deploy-as-root $machine $password
        ('nix-env -p /nix/var/nix/profiles/system --set "$1"'
          + ' && "$1/bin/switch-to-configuration" switch')
        [$system])
        | ignore
      (toh-cli output "deploy" { machine: $machine.name, system: $system }
        --subject $machine.name)
    }
  }
}

# Build the image of a machine and write its age key into its root filesystem,
# so that it decrypts its secrets from its first boot; the image lands in the
# current directory, named after the machine
def "main install" [
  --machine: string # The machine to install, picked when missing
  --flake: string # The flake of the deployment, the one of the CLI by default
  --variant: string # The variant of its image, the one of the machine by default
] {
  toh-cli action {
    let machine = deploy-machine $machine
    let flake = $flake | default $deploy_program.flake
    let variant = $variant | default $machine.imageVariant
    let age_key = (toh-cli external secret "install-age-key"
      $deploy_program.keys.age --machine $machine.name)
    let image = $env.PWD | path join $"($machine.name).img"

    let built = toh-cli change $"Building the image of ($machine.name)" {
      (deploy-build $flake "image"
        ($"nixosConfigurations.($machine.configuration)"
          + $".config.system.build.images.($variant)"))
    }

    toh-cli change $"Copying the image to ($image)" {
      deploy-copy-image $built $image
    } | ignore

    toh-cli change $"Writing the age key of ($machine.name) into ($image)" {
      let offset = deploy-root-offset $image
      let key = toh-cli private-file "age-key" $age_key
      let path = $machine.ageKeyPath | deploy-debugfs-quote
      let directory = $machine.ageKeyPath | path dirname
      let commands = (deploy-directories $directory
        | each { |parent| $"mkdir ($parent | deploy-debugfs-quote)" }
        | append [
            $"write ($key | deploy-debugfs-quote) ($path)"
            $"set_inode_field ($path) mode 0100400"
            $"set_inode_field ($path) uid 0"
            $"set_inode_field ($path) gid 0"
            $"set_inode_field ($directory | deploy-debugfs-quote) mode 040700"
          ])
      (toh-cli external execute "install-write-age-key"
        $"Writing the age key into ($image)"
        [debugfs -w -f - $"($image)?offset=($offset)"]
        --subject $machine.name
        --stdin ($commands | str join "\n"))
        | ignore
      (toh-cli output "install" { machine: $machine.name, image: $image }
        --subject $machine.name)
    }
  }
}

def deploy-machine [name?: string]: nothing -> record {
  let machines = $deploy_program.machines
  let name = toh-cli pick "machine" ($machines | columns) --value $name
  $machines | get $name | merge { name: $name }
}

# NOTE: the subject of a build is what it builds, `system` or `image`
def deploy-build [
  flake: string
  subject: string
  attribute: string
]: nothing -> string {
  (toh-cli external execute "deploy-build" $"Building ($attribute)"
    [nix ...(deploy-nix-features) build --no-link --print-out-paths
      $"($flake)#($attribute)"]
    --subject $subject)
    | str trim
}

# NOTE: an image of NixOS is a folder with the image file somewhere in it
def deploy-copy-image [built: string, image: string] {
  let files = (toh-cli external execute "install-find-image"
    $"Finding the image in ($built)"
    [find $built -type f "(" -name "*.img" -o -name "*.raw" ")"])
    | lines
    | where {|file| $file != "" }
    | sort
  if ($files | is-empty) {
    error make { msg: $"($built) holds no image to write to a disk" }
  }
  (toh-cli external execute "install-copy-image" "Copying the image"
    [install -m 600 ($files | first) $image])
}

# Runs a script of sh as root on a machine, through sudo, which reads the
# password from stdin, followed by what the script reads
#
# NOTE: sudo reads its password from stdin up to the first newline when stdin
# is no terminal, and leaves the rest to the program it runs
def deploy-as-root [
  machine: record
  password: string
  script: string
  arguments: list<string>
  --input: string = ""
] {
  (toh-cli external remote "deploy-as-root"
    $"Running as root on ($machine.name)"
    $machine $deploy_program.port
    [sudo -S -p "" sh -c $script sh ...$arguments]
    --stdin $"($password)\n($input)")
}

def deploy-nix-features []: nothing -> list<string> {
  [--extra-experimental-features "nix-command flakes"]
}

# The offset in bytes of the root filesystem in an image, the last partition
# of Linux in its table, which debugfs opens without mounting it
def deploy-root-offset [image: string]: nothing -> int {
  let table = (toh-cli external execute "install-partitions"
    "Reading the partitions of the image" [sfdisk --json $image])
    | from json
    | get partitiontable
  let linux = ["83" "0FC63DAF-8483-4772-8E79-3D69D8477DE4"]
  let roots = $table.partitions
    | where { |partition| ($partition.type | str uppercase) in $linux }
  if ($roots | is-empty) {
    error make { msg: $"The image ($image) has no partition of Linux" }
  }
  ($roots | last).start * ($table.sectorsize? | default 512)
}

# Every directory from the root down to the given one, which debugfs makes one
# at a time; it says so and goes on for one that is there already
def deploy-directories [directory: string]: nothing -> list<string> {
  let parts = $directory | path split | skip 1
  $parts
    | enumerate
    | each { |part| "/" + ($parts | first ($part.index + 1) | str join "/") }
}

def deploy-debugfs-quote []: string -> string {
  $"\"($in | str replace --all '"' '\"')\""
}
