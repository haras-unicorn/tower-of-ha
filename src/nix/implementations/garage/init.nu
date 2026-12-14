use toh *

let keys = r#'{{{TOH_GARAGE_INIT_KEYS}}}'# | from json
let buckets = r#'{{{TOH_GARAGE_INIT_BUCKETS}}}'# | from json
let backup_key = r#'{{{TOH_GARAGE_INIT_BACKUP_KEY}}}'# | from json
let layout_version = r#'{{{TOH_GARAGE_INIT_LAYOUT_VERSION}}}'#
let capacity = r#'{{{TOH_GARAGE_INIT_CAPACITY}}}'#
let retries = r#'{{{TOH_GARAGE_INIT_RETRIES}}}'# | from json

def "main" [] {
  layout
  wait healthy
  import keys
  create buckets
  print "Garage initialization complete"
}

# Puts this node into the layout, unless it is there already, and applies it
def layout [] {
  let node = retry "Getting the node id" $retries {
    (timeout $"($retries.timeout)s" garage node id) | complete
  }
  let node_id = $node.stdout | str trim | lines | first | split row '@' | first

  let layout = retry "Showing the layout" $retries {
    (timeout $"($retries.timeout)s" garage layout show) | complete
  }

  if ($layout.stdout | str contains $node_id) {
    print "The node is in the layout already"
  } else {
    retry $"Assigning the node ($node_id) to the layout" $retries {
      (
        timeout $"($retries.timeout)s"
          garage layout assign -z dc1 -c $capacity $node_id
      ) | complete
    } | ignore
  }

  retry $"Applying the layout version ($layout_version)" $retries {
    (
      timeout $"($retries.timeout)s"
        garage layout apply --version $layout_version
    ) | complete
  } --until { |output|
    (
      $output.exit_code == 0
      or ($output.stderr | str contains "already exists")
      or ($output.stderr | str contains "Invalid new layout version")
    )
  } | ignore
}

def "wait healthy" [] {
  retry "Waiting for Garage to be healthy" $retries {
    (timeout $"($retries.timeout)s" garage status) | complete
  } --until { |output|
    (
      $output.exit_code == 0
      and ($output.stdout | str downcase | str contains "healthy")
    )
  } | ignore
}

# Imports every key that is not there already
def "import keys" [] {
  for key in $keys {
    let id = open $key.keyId | str trim
    retry $"Importing the key ($key.keyId)" $retries {
      let found = (timeout $"($retries.timeout)s" garage key info $id) | complete
      if $found.exit_code == 0 {
        $found
      } else {
        (
          timeout $"($retries.timeout)s"
            garage key import $id (open $key.secretKey | str trim) --yes
        ) | complete
      }
    } | ignore
  }
}

# Creates every bucket that is not there already, and lets its key and the key
# of the backups read and write it
def "create buckets" [] {
  for entry in $buckets {
    let keys = [$entry.keyId] | append $backup_key | compact | uniq

    retry $"Creating the bucket ($entry.bucket)" $retries {
      let found = (
        timeout $"($retries.timeout)s" garage bucket info $entry.bucket
      ) | complete
      if $found.exit_code == 0 {
        $found
      } else {
        (
          timeout $"($retries.timeout)s" garage bucket create $entry.bucket
        ) | complete
      }
    } | ignore

    for key in $keys {
      retry $"Letting the key ($key) use the bucket ($entry.bucket)" $retries {
        (
          timeout $"($retries.timeout)s"
            garage bucket allow
              --read
              --write
              --key (open $key | str trim)
              $entry.bucket
        ) | complete
      } | ignore
    }
  }
}
