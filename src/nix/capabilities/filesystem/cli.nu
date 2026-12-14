use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let filesystem_capability = r#'{{{TOH_CLI_FILESYSTEM}}}'# | from json

# NOTE: the snapshot of CephFS a backup reads, by the same name each time, so
# that restic sees the same paths and reads only the files that changed
const filesystem_snapshot = "toh-backup"

# Back up the whole filesystem of the cluster into the repository of the
# backups, from a snapshot that freezes every file at one moment while the
# backup reads it, and read the backup again to check that it opens
def "main backup filesystem" [
  --repository: string # The repository, the one of the cluster by default
  --backup: string # The backup it is a part of, a new one by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let backup = $backup | default (toh-cli backup-id)
    let directory = toh-cli mount-directory "filesystem"

    toh-cli change "Backing up the filesystem" {
      let snapshot = filesystem-mounted $directory {
        let frozen = [$directory ".snap" $filesystem_snapshot] | path join
        if ($frozen | path exists) {
          filesystem-forget $frozen
        }
        (toh-cli execute "Taking a snapshot of the filesystem"
          [mkdir $frozen])
          | ignore

        let outcome = try {
          { snapshot: (toh-cli backup-directory "filesystem" $backup $frozen) }
        } catch {|error|
          { error: ($error.msg? | default "something went wrong") }
        }
        filesystem-forget $frozen
        if "error" in $outcome {
          error make { msg: $outcome.error }
        }
        $outcome.snapshot
      }
      toh-cli read-backup "the files" $snapshot
    }
      | ignore

    { backup: $backup }
  }
}

# Restore the filesystem of the cluster from a backup: the whole filesystem,
# or only one folder of it, which gets back the files it held then and loses
# those written since
def "main restore filesystem" [
  --repository: string # The repository, the one of the cluster by default
  --backup: string = "latest" # The backup, the latest by default
  --directory: string # Only this folder, like /srv/files, all by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let which = $directory | default "the whole filesystem"
    let what = $"Restoring ($which) from the backup ($backup)"
    let inside = $directory | default "/" | path split | skip 1

    toh-cli change --destructive $what {
      let snapshot = toh-cli backup-snapshots "filesystem" $backup | last
      let mount = toh-cli mount-directory "filesystem"
      filesystem-mounted $mount {
        # NOTE: the snapshots of CephFS are in `.snap`, which a restore leaves
        # alone; restic also deletes nothing without an exclude
        (toh-cli restore-directory $"Restoring ($which)" $snapshot.id
          ([($snapshot.paths | first) ...$inside] | path join)
          ([$mount ...$inside] | path join)
          ["/.snap"])
      }
    }
      | ignore

    { backup: $backup, directory: ($directory | default "/") }
  }
}

# Mounts the whole filesystem with ceph-fuse while the body runs, as the client
# the implementation hands the CLI.
#
# NOTE: without the checks of permissions in the client, a user that is not
# root reads and writes every file, as a backup and a restore have to; the key
# of the client allows it anyway
def --env filesystem-mounted [directory: string, body: closure] {
  let backup = $filesystem_capability.backup
  let keyring = (toh-cli private-file "ceph.keyring"
    $"[client.($backup.user)]\n\tkey = (toh-cli secret $backup.key)\n")
  let sockets = toh-cli private-directory "ceph"
  let settings = [
    "[global]"
    $"mon host = ($backup.monitors)"
    $"keyring = ($keyring)"
    "log to file = false"
    $"admin socket = ($sockets | path join 'client.asok')"
    "[client]"
    $"client fs = ($backup.name)"
    "client permissions = false"
    "fuse default permissions = false"
  ]
  let conf = toh-cli private-file "ceph.conf" ($settings | str join "\n" | $in + "\n")

  (toh-cli mounted "the filesystem"
    [ceph-fuse --foreground --conf $conf --id $backup.user $directory]
    $directory
    $body)
}

def filesystem-forget [frozen: string] {
  (toh-cli execute "Dropping the snapshot of the filesystem" [rmdir $frozen])
    | ignore
}
