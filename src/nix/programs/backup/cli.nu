use toh-cli

# Back up every capability of the cluster with backups, one after the other,
# as one backup
def "main backup" [
  --repository: string # The repository, the one of the cluster by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let backup = toh-cli backup-id

    let capabilities = toh-cli change "Backing up every capability" {
      backup-capabilities | each {|capability|
        let result = (toh-cli external step "backup-capability"
          $"Backing up ($capability)" (application file)
          [backup $capability --backup $backup]
          --subject $capability)
        { capability: $capability, result: $result }
      }
    }

    { backup: $backup, capabilities: $capabilities }
  }
}

# Restore every capability that a backup holds, one after the other, in the
# order they were backed up; each loses what was written since
def "main restore" [
  --repository: string # The repository, the one of the cluster by default
  --backup: string = "latest" # The backup, the latest by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let backups = toh-cli external backups "restore-backups"
    let picked = if $backup == "latest" {
      $backups | last
    } else {
      $backups | where backup == $backup | get -o 0
    }
    if $picked == null {
      error make { msg: $"There is no backup ($backup)" }
    }

    let what = $"Restoring every capability from the backup ($picked.backup)"
    let capabilities = toh-cli change --destructive $what {
      backup-capabilities
        | where {|capability| $capability in $picked.capabilities }
        | each {|capability|
            let result = (toh-cli external step "restore-capability"
              $"Restoring ($capability)" (application file)
              [restore $capability --backup $picked.backup]
              --subject $capability)
            { capability: $capability, result: $result }
          }
    }

    { backup: $picked.backup, capabilities: $capabilities }
  }
}

# Make the restic repository the backups of the cluster go to; its password is
# a secret of the cluster, and without it no backup opens
def "main backup init" [
  --repository: string # The repository, the one of the cluster by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let made = toh-cli change "Making the repository of the backups" {
      toh-cli external backup-init "backup-init"
    }

    {
      repository: $made
      password: (
        "The password of the backups is a secret of the cluster. Keep a copy"
        + " of it somewhere another person you trust can reach, because a"
        + " backup that needs the cluster to open is no help once the cluster"
        + " is gone."
      )
    }
  }
}

# List the backups in the repository, the newest last, with the capabilities
# each holds
def "main backup list" [
  --repository: string # The repository, the one of the cluster by default
  --capability: string # Only the backups that hold this capability
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    toh-cli external backups "backup-list"
      | where {|backup|
          $capability == null or $capability in $backup.capabilities
        }
  }
}

# The capabilities with backups, in the order they back up
def backup-capabilities []: nothing -> list<string> {
  $env.TOH_CLI_BACKUP? | default "{}" | from json | get -o capabilities | default []
}
