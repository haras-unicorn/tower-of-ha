let backup_commands = r#'{{{TOH_CLI_BACKUP_COMMANDS}}}'# | from json
let restore_commands = r#'{{{TOH_CLI_RESTORE_COMMANDS}}}'# | from json

def "main backup physical" [] {
  toh backup $backup_commands.physical
}

def "main backup logical" [] {
  toh backup $backup_commands.logical
}

def "main restore physical" [] {
  $in | toh restore $restore_commands.physical
}

def "main restore logical" [] {
  $in | toh restore $restore_commands.logical
}

def "toh backup" [commands: string] {
  let cwd = pwd
  let export_dir = $"($cwd)/backup-(date now | format date "%Y_%m_%d-%H_%M_%S")"
  mkdir $export_dir
  let work_dir = mktemp -d
  let data_dir = $"($work_dir)/data"
  mkdir $data_dir

  cd $data_dir
  nu -c $commands

  cd $work_dir
  openssl rand -base64 6 > pass # NOTE: 6 for 8 characters
  let pass = $"(cat pass)"

  ssh-keygen -a 100 -t ed25519 -C backup -N $pass -f ./ssh
  mv ssh ssh-private
  mv ssh.pub ssh-public
  ssh-to-age -i ssh-public -o age-public
  with-env { SSH_TO_AGE_PASSPHRASE: $pass } { ssh-to-age -private-key -i ssh-private -o age-private }
  tar -C $data_dir -czf - . | age -R age-public > backup.tar.gz.age

  mv ssh-public ssh-private backup.tar.gz.age $export_dir
  cd $cwd
  rm -rf $work_dir

  echo $"Backup created at '($export_dir)' with password '($pass)'"
}

def "toh restore" [commands: string] {
  let cwd = pwd
  let work_dir = mktemp -d
  let pass_file = [ $work_dir pass ] | path join
  let age_file = [ $work_dir age-private ] | path join
  let data_dir = $"($work_dir)/data"
  mkdir $data_dir

  let backups = ls
    | where type == dir
    | get name
    | where { str starts-with backup }
    | sort --reverse
  if ($backups | length) == 0 {
    print -e "No backups found"
    exit 1
  }
  let backup_dir = $backups | first | path expand
  cd $backup_dir

  if ($in | is-empty) {
    $in | save -f $pass_file
  } else if not ("pass" | path exists ) {
    (systemd-ask-password
      --emoji=no
      --echo=no
      --timeout=0
      'Enter backup passphrase:') | save -f $pass_file
    printf "%s" "$PASS" > "$WORK_DIR/pass"
  } else {
    cp -f pass $pass_file
  }

  with-env {
    SSH_TO_AGE_PASSPHRASE: (cat $pass_file)
  } {
    ssh-to-age -private-key -i ssh-private -o $age_file
  }

  age -d -i $age_file -o $"($work_dir)/backup.tar.gz" backup.tar.gz.age
  mkdir $data_dir
  tar -xzf $"($work_dir)/backup.tar.gz" -C $data_dir

  cd $data_dir
  nu -c $commands

  cd $cwd
  rm -rf $work_dir
  echo $"Restore complete from '(basename $backup_dir)'."
}
