use toh-cli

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
      toh-cli backup-init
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

# List the backups in the repository, the newest last
def "main backup list" [
  --repository: string # The repository, the one of the cluster by default
  --capability: string # Only the backups of this capability, like database
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    toh-cli backups $capability
  }
}
