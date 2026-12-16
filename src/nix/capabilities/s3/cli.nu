use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let s3_capability = r#'{{{TOH_CLI_S3}}}'# | from json

# NOTE: the name rclone knows the S3 store of the cluster by, from the
# environment rclone gets, and not from a file of its own
const s3_remote = "toh"

# Run s3cmd against the S3 store of the cluster, logged in as one of its users
def --wrapped "main s3" [
  --user: string # The user to log in as
  ...arguments: string # What s3cmd runs, like `ls s3://bucket`
] {
  toh-cli action {
    let logins = $s3_capability.logins
    let user = toh-cli pick "s3 user" ($logins | columns) --value $user
    let login = $logins | get $user
    if ($arguments | is-empty) {
      error make { msg: "Pass s3cmd a command, like ls" }
    }

    let keys = {
      AWS_ACCESS_KEY_ID: (toh-cli external secret "s3-access-key"
        $login.accessKey)
      AWS_SECRET_ACCESS_KEY: (toh-cli external secret "s3-secret-key"
        $login.secretKey)
    }
    let endpoint = $"($s3_capability.host):($s3_capability.port)"

    let printed = (toh-cli external execute "s3-command"
      $"Running s3cmd as ($user)"
      [
        s3cmd
        "--ssl"
        $"--host=($endpoint)"
        $"--host-bucket=($endpoint)"
        ...$arguments
      ]
      --environment $keys)
    (toh-cli output "s3-command" { what: $"s3cmd as ($user)", output: $printed }
      --subject $user --pipe output)
  }
}

# Back up every bucket of the cluster into the repository of the backups,
# straight from the S3 store, which rclone mounts, and read the backup again to
# check that it opens
def "main backup s3" [
  --repository: string # The repository, the one of the cluster by default
  --backup: string # The backup it is a part of, a new one by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let backup = $backup | default (toh-cli backup-id)
    let environment = s3-rclone-environment
    let buckets = s3-buckets $environment
    let directory = toh-cli external mount-directory "s3-backup-directory" "s3"

    toh-cli change "Backing up the buckets" {
      let snapshot = (toh-cli external mounted "s3-backup-mount" "the buckets"
        [rclone mount $"($s3_remote):" $directory --read-only]
        $directory
        --environment $environment
        {
          (toh-cli external backup-directory "s3-backup-buckets"
            "s3" $backup $directory)
        })
      toh-cli external read-backup "s3-backup-read" "the buckets" $snapshot
      (toh-cli output "backup-s3" { backup: $backup, buckets: $buckets }
        --subject $backup)
    }
  }
}

# Restore the buckets of the cluster from a backup: every bucket of the backup,
# or only one, which gets back the objects it held then and loses those written
# since; the buckets have to be there, and every object goes from the backup
# straight into its bucket
def "main restore s3" [
  --repository: string # The repository, the one of the cluster by default
  --backup: string = "latest" # The backup, the latest by default
  --bucket: string # Only this bucket, every one of the backup by default
] {
  toh-cli action {
    if $repository != null {
      $env.TOH_CLI_BACKUP_REPOSITORY = $repository
    }
    let environment = s3-rclone-environment
    let which = $bucket | default "every bucket"
    let what = $"Restoring ($which) from the backup ($backup)"

    toh-cli change --destructive ($bucket | default "s3") $what {
      let snapshot = (toh-cli external backup-snapshots "s3-restore-snapshots"
        "s3" $backup)
        | last
      let held = toh-cli external backup-files "s3-restore-files" $snapshot
        | each {|node|
            let parts = $node.inside | split row "/"
            $node | insert bucket ($parts | first) | insert key ($parts | skip 1 | str join "/")
          }
      let buckets = $held
        | where {|node| $node.type == "dir" and $node.key == "" }
        | get bucket
        | where {|name| $bucket == null or $name == $bucket }
      if ($buckets | is-empty) {
        error make { msg: $"The backup ($backup) holds no ($which)" }
      }

      for name in $buckets {
        let objects = $held | where {|node| $node.type == "file" and $node.bucket == $name }
        for object in $objects {
          (toh-cli external restore-stream "s3-restore-object"
            $"Restoring ($name)/($object.key)" $snapshot.id
            $object.path [rclone rcat $"($s3_remote):($name)/($object.key)"]
            --subject $"($name)/($object.key)"
            --environment $environment)
        }
        s3-delete-others $environment $name ($objects | get key)
      }
      (toh-cli output "restore-s3" { backup: $backup, buckets: $buckets }
        --subject $backup)
    }
  }
}

# The environment that tells rclone how to reach the S3 store as the user of
# the backups
def --env s3-rclone-environment []: nothing -> record {
  let user = $s3_capability.backup.user
  if $user == null {
    error make { msg: "The S3 store of the cluster has no backups" }
  }

  let login = $s3_capability.logins | get $user
  let access = toh-cli external secret "s3-backup-access-key" $login.accessKey
  let secret = toh-cli external secret "s3-backup-secret-key" $login.secretKey
  let prefix = $"RCLONE_CONFIG_($s3_remote | str uppercase)"
  {
    $"($prefix)_TYPE": "s3"
    $"($prefix)_PROVIDER": "Other"
    $"($prefix)_ENDPOINT": $"https://($s3_capability.host):($s3_capability.port)"
    $"($prefix)_REGION": $s3_capability.region
    $"($prefix)_FORCE_PATH_STYLE": "true"
    $"($prefix)_ACCESS_KEY_ID": $access
    $"($prefix)_SECRET_ACCESS_KEY": $secret
  }
}

# Deletes the objects of a bucket that a restore did not bring back, which came
# after the backup
def --env s3-delete-others [
  environment: record
  bucket: string
  kept: list<string>
] {
  let others = (
    toh-cli external execute "s3-restore-objects"
      $"Listing the objects of ($bucket)"
      [rclone lsf --recursive --files-only $"($s3_remote):($bucket)"]
      --subject $bucket
      --environment $environment
  )
    | lines
    | where {|key| $key != "" and $key not-in $kept }
  if ($others | is-empty) {
    return
  }

  let list = toh-cli private-file $"s3-others-($bucket)" ($others | str join "\n")
  (toh-cli external execute "s3-restore-delete"
    $"Deleting the objects of ($bucket) that came after the backup"
    [rclone delete $"($s3_remote):($bucket)" --files-from-raw $list]
    --subject $bucket
    --environment $environment)
    | ignore
}

# The buckets the user of the backups reaches, which a backup holds
def s3-buckets [environment: record]: nothing -> list<string> {
  (toh-cli external execute "s3-buckets" "Listing the buckets"
    [rclone lsf --dirs-only $"($s3_remote):"]
    --environment $environment)
    | lines
    | where {|line| $line != "" }
    | each {|line| $line | str trim --right --char "/" }
}
