let cluster = r#'{{{TOH_CLI_CLUSTER}}}'# | from json
let age_key_paths_per_machine = r#'{{{TOH_CLI_AGE_KEY_PATHS_PER_MACHINE}}}'# | from json
let source = r#'{{{TOH_CLI_SOURCE}}}'# | from json
let secrets = r#'{{{TOH_CLI_SECRETS}}}'# | from json

def "main machine pass" [machine?: string] {
 toh machine pick --with-secrets $machine | get secrets."pass-priv"
}

def "main deploy" [machine?: string] {
  let machine = toh machine pick --with-secrets $machine
  let age_key_path = $age_key_paths_per_machine | get $machine.name
  let age_key_dir = $age_key_path | path dirname
  if ($machine.name == (open --raw /etc/hostname | str trim)) {
    sudo mkdir -p $age_key_dir
    sudo chmod 700 $age_key_dir
    $machine.secrets."age-private" | sudo tee $age_key_path
    sudo chmod 400 $age_key_path
    sudo nixos-rebuild switch --flake $"(toh flake)#($machine.name)"
  } else {
    ssh-agent bash -c $"
      echo '($machine.secrets."ssh-private")' \\
        | ssh-add - \\
      && export SSHPASS='($machine.secrets."pass-priv")' \\
      && sshpass -e ssh ($machine.meta.network.ip) sudo bash -c '
        mkdir -p \"($age_key_dir)\" \\
        && chmod 700 \"($age_key_dir)\" \\
        && echo \"($machine.secrets."age-private")\" \\
          | sudo tee \"($age_key_path)\" \\
        && chmod 400 \"($age_key_path)\"
      ' \\
      && sshpass -e deploy \\
        --skip-checks \\
        --interactive-sudo true \\
        --hostname ($machine.meta.network.ip) \\
        -- '(toh flake)#($machine.name)' \\
    "
  }
}

def "main image" [machine?: string, --format: string] {
  let wd = pwd
  let tmp = mktemp -d
  cd $tmp

  let machine = toh machine pick --with-secrets $machine
  let age_key_path = $age_key_paths_per_machine | get $machine.name
  let format = if $format == null { "sd-aarch64" } else { $format }

  let raw = (nixos-generate
    --show-trace
    --system $machine.system.nixpkgs.system
    --format $format
    --flake $"(toh flake)#($machine.configuration)")

  let compressed = ls ($raw
    | path dirname --num-levels 2
    | path join "sd-image")
    | get name
    | first
  unzstd $compressed -o image.img
  chmod 644 image.img

  let age = $machine.secrets."age-private"
    | str replace -a "\\" "\\\\"
    | str replace -a "\n" "\\n"
    | str replace -a "\"" "\\\""

  let commands = $"run
mount /dev/sda2 /
mkdir-p /root
chmod 700 /root
write \"($age_key_path)\" \"($age)\"
chmod 400 \"($age_key_path)\"
exit"

  echo $commands | guestfish --rw -a image.img
  mv image.img $wd

  cd $wd
  rm -rf $tmp
}

def "toh machine current" [--with-secrets] {
  if $with_secrets {
    toh machine pick (hostname) --with-secrets
  } else {
    toh machine pick (hostname)
  }
}

def "toh machine pick" [--with-secrets, name?: string] {
  let name = if $name == null {
    gum choose --header "Pick machine name:" ...(toh cluster machine-list | get name )
  } else {
    $name
  }

  let machine = toh cluster machines | get $name
  if not $with_secrets {
    $machine
  }

  $machine | insert secrets (toh secrets machine $machine.name)
}

def "toh cluster machine-list" [--with-secrets] {
  if $with_secrets {
    toh cluster --with-secrets
  } else {
    toh cluster
  } | get machineList
}

def "toh cluster machines" [--with-secrets] {
  if $with_secrets {
    toh cluster --with-secrets
  } else {
    toh cluster
  } | get machines
}

def "toh cluster" [--with-secrets] {
  if not $with_secrets {
    return $cluster
  }

  let secrets = toh secrets machines
  let machineList = $cluster.machineList
    | insert secrets { ($secrets | get -o $in.name) }

  $cluster
    | update machineList $machineList
    | update machines {
        $machineList
          | each {
              {
                key: $in.name
                value: $in
              }
            }
          | transpose -idr
      }
}

def "toh flake" [] {
  if ($env.TOH_CLI_FLAKE | is-not-empty) {
    $"path:(flake-root)"
  } else {
    $source.flake
  }
}

def "toh secrets machines" [] {
  if ($secrets.directories.machines | path exists) {
    ls $secrets.directories.machines
      | each {
          {
            key: (basename $in.name),
            value: (
              ls $in.name
                | each {
                    {
                      key: (basename $in.name)
                      value: (open --raw $in.name)
                    }
                  }
                | transpose -idr
            )
          }
        }
      | transpose -idr
  } else {
    bao kv get -format=json $secrets.keys.machines
      | from json
      | get data.data
  }
}

def "toh secrets machine" [name: string] {
  if ([ $secrets.directories.machines $name ] | path join | path exists) {
    ls ([ $secrets.directories.machines $name ] | path join)
      | each {
          {
            key: (basename $in.name),
            value: (open --raw $in.name)
          }
        }
      | transpose -idr
  } else {
    bao kv get -format=json $"($secrets.keys.machines)/($name)"
      | from json
      | get data.data
  }
}

def "toh secrets cluster" [] {
  if ($secrets.directories.cluster | path exists) {
    ls $secrets.directories.cluster
      | each { { key: (basename $in.name), value: (open --raw $in.name) } }
      | transpose -dr
  } else {
    bao kv get -format=json $secrets.keys.cluster
      | from json
      | get data.data
  }
}

def "toh secrets external" [] {
  if ($secrets.directories.external | path exists) {
    ls $secrets.directories.external
      | each { { key: (basename $in.name), value: (open --raw $in.name) } }
      | transpose -dr
  } else {
    bao kv get -format=json $secrets.keys.external
      | from json
      | get data.data
  }
}
