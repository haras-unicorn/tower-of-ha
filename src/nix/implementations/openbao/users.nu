use toh *

let age_path = r#'{{{TOH_OPENBAO_AGE_PATH}}}'#
let token_path = r#'{{{TOH_OPENBAO_TOKEN_PATH}}}'#
let response_path = r#'{{{TOH_OPENBAO_RESPONSE_PATH}}}'#
let metadata_path = r#'{{{TOH_OPENBAO_METADATA_PATH}}}'#
let age_key = r#'{{{TOH_OPENBAO_AGE_KEY}}}'#
let machine_name = r#'{{{TOH_OPENBAO_MACHINE_NAME}}}'#
let machines_key = r#'{{{TOH_OPENBAO_MACHINES_KEY}}}'#
let keys_mount = r#'{{{TOH_OPENBAO_KEYS_MOUNT}}}'#
let address = r#'{{{TOH_OPENBAO_ADDRESS}}}'#
let machine_password_path = r#'{{{TOH_OPENBAO_MACHINE_PASSWORD_PATH}}}'#
let offer_port = r#'{{{TOH_OPENBAO_OFFER_PORT}}}'# | into int
let retries = r#'{{{TOH_OPENBAO_RETRIES}}}'# | from json

# NOTE: Nushell runs the subcommands of main only when main itself exists
def main [] {}

# Fetches the age key of this machine, from OpenBao with the token of an
# earlier boot, or else from a machine that offers it on the local network
def "main fetch-age-key" [] {
  if ($age_path | path exists) {
    print "The age key is there already"
    return
  }

  if ($token_path | path exists) and ($metadata_path | path exists) {
    print "The token and metadata of OpenBao are there"
    age key from openbao | save age key
    return
  }

  print "The token and metadata of OpenBao are not there"
  age key from offerers | save age key
}

def "main shred-age-key" [] {
  shred $age_path
  if ($response_path | path exists) {
    shred $response_path
  }
  print "The age key is shredded"
}

# Logs in as this machine and saves a token that lasts the given hours
def "main token" [hours: int] {
  let login = retry "Logging into OpenBao" $retries {
    (bao-run $address null
      login
      -token-only
      -method=userpass
      $"username=($machine_name)"
      $"password=(open --raw $machine_password_path)")
  }
  let login_token = $login.stdout | str trim

  let created = retry "Creating a token" $retries {
    bao-run $address $login_token token create -format=json $"-ttl=($hours)h"
  }

  $created.stdout | from json | get auth.client_token | save token
}

def "age key from openbao" [] {
  let metadata = open $metadata_path
  let token = open --raw $token_path | str trim

  let output = first answer "OpenBao" $metadata.servers { |server|
    (bao-run $server $token
      kv get -format=json $"-mount=($keys_mount)"
      $"($machines_key)/($machine_name)")
  }
  $output.stdout | from json | get data.data | get $age_key | str trim
}

def "age key from offerers" [] {
  let output = first answer "an offerer" (offerers) { |server|
    (timeout $"($retries.timeout)s" curl -kv $"https://($server)") | complete
  }
  $output.stdout
}

# The record of `complete` of the first server that answers the task, tried
# one after the other
def "first answer" [what: string, servers: list, task: closure] {
  if $servers == [ ] {
    error make { msg: $"No server of ($what) to fetch the age key from" }
  }

  for server in $servers {
    let output = try {
      retry $"Fetching the age key from ($what) at ($server)" $retries {
        do $task $server
      }
    } catch { |error|
      print $"($what) at ($server) did not answer: ($error.msg)"
      null
    }

    if $output != null {
      return $output
    }
  }

  error make { msg: $"No server of ($what) answered with the age key" }
}

# The machines of the local networks that listen on the port of the offer
def offerers [] {
  ls /sys/class/net/*/device
    | get name
    | path dirname
    | path basename
    | each {
        ip -j addr show dev $in
          | from json
          | each {
              get addr_info
                | where family == inet
                | where prefixlen >= 24
                | select prefixlen broadcast
            }
          | flatten
      }
    | flatten
    | each {
        ((ipcalc $"($in.broadcast)/($in.prefixlen)" --network
          | split row "="
          | last)
          + "/"
          + ($in.prefixlen | into string))
      }
    | each {
        (rustscan
          --addresses $in
          --ports $offer_port
          --timeout ($retries.timeout * 1000)
          --greppable)
          | lines
          | each { split row " " | first }
      }
    | flatten
    | each { $"($in):($offer_port)" }
}

def "save age key" [] {
  let key = $in
  make folder
  $key | save -f $response_path
  mv $response_path $age_path
  chmod 400 $age_path
  chown root:root $age_path
  print "The age key is saved"
}

def "save token" [] {
  let token = $in
  make folder
  $token | save -f $response_path
  mv $response_path $token_path
  chmod 400 $token_path
  chown root:root $token_path
  print "The token is saved"
}

# NOTE: the folder of the age key and the files of OpenBao is not there on
# the first boot of a machine, and only root may look into it
def "make folder" [] {
  let folder = $response_path | path dirname
  if not ($folder | path exists) {
    mkdir $folder
    chmod 700 $folder
  }
}

def shred [path: path] {
  let result = ^shred -zu $path | complete
  if $result.exit_code == 0 {
    return
  }

  # NOTE: in the tests the age key is a link into the store, which is read
  # only, so shred cannot overwrite it and the link is only removed
  if ($result.stderr | str contains "Read-only file system") {
    rm -f $path
  }
}

# One try of a bao command at the address with the token, or none when it
# is null
def --wrapped bao-run [address: string, token: any, ...arguments] {
  with-env { BAO_ADDR: $address BAO_TOKEN: $token } {
    (timeout $"($retries.timeout)s" bao ...$arguments) | complete
  }
}
