use toh *

let database_env_file = r#'{{{TOH_DATABASE_INIT_DATABASE_ENV_FILE}}}'#
let hash = r#'{{{TOH_DATABASE_INIT_HASH}}}'#
let superusers = r#'{{{TOH_DATABASE_INIT_SUPERUSERS}}}'# | from json
let sql_scripts = r#'{{{TOH_DATABASE_INIT_SQL_SCRIPTS}}}'# | from json
let nushell_scripts = r#'{{{TOH_DATABASE_INIT_NUSHELL_SCRIPTS}}}'# | from json
let systemd_units = r#'{{{TOH_DATABASE_INIT_SYSTEMD_UNITS}}}'# | from json
let retries = r#'{{{TOH_DATABASE_INIT_RETRIES}}}'# | from json
let script_timeout = r#'{{{TOH_DATABASE_INIT_SCRIPT_TIMEOUT}}}'# | into int
let wait_timeout = r#'{{{TOH_DATABASE_INIT_WAIT_TIMEOUT}}}'# | into int

# Sets up the cluster on every machine, and then runs the init of the apps on
# the one machine that takes the lock for the hash of this init; the others
# wait for it. A run that failed is resumed from the step that failed.
def "main" [] {
  open --raw $database_env_file | from toml | load-env

  initialize cluster
  initialize table

  let lock = lock
  if $lock.completed {
    print "The init of this hash is done already"
    return
  }

  if not $lock.acquired {
    wait for init
    return
  }

  let failure = $lock.failure
  if $failure == null {
    apply sql
    apply systemd
    apply nushell
  } else if $failure.type == "sql" {
    apply sql $failure.name
    apply systemd
    apply nushell
  } else if $failure.type == "systemd" {
    apply systemd $failure.name
    apply nushell
  } else {
    apply nushell $failure.name
  }

  record success
  print $"The init of the hash '($hash)' is done"
}

# Sets the passwords of the superusers, through stdin so that they are not in
# the process list
def "initialize cluster" [] {
  let sql = (
    $superusers
      | each { |user|
        let password = open --raw $user.password | str replace --all "'" "''"
        $"alter user ($user.name) with password '($password)';"
      }
      | str join "\n"
  )

  retry "Initializing the cluster" $retries {
    with-env { PGPASSWORD: null } {
      (
        $sql | timeout $"($retries.timeout)s"
          psql --set=ON_ERROR_STOP=on --single-transaction -f -
      ) | complete
    }
  } | ignore
}

# Makes the table in which the init of every hash takes its lock
def "initialize table" [] {
  let sql = r#'
    select 'create database __toh_initialization'
    where not exists (select from pg_database where datname = '__toh_initialization')\gexec
    \c __toh_initialization
    create table if not exists initializations (
      hash text primary key,
      status text,
      timestamp timestamp with time zone default now(),
      type text default null,
      name text default null
    );
  '#
  retry "Making the table of the init" $retries {
    (
      $sql | timeout $"($script_timeout)s" psql --set=ON_ERROR_STOP=on -f -
    ) | complete
  } | ignore
}

# Takes the lock of the init of this hash, unless another machine has it or
# the init is done; a failed init can be taken again, and says where it failed
def lock []: nothing -> record {
  let sql = $"
    with
      update_failed as \(
        update initializations
        set status = 'running', timestamp = now\(\)
        where hash = '($hash)' and status = 'failed'
        returning type, name
      \),
      insert_new as \(
        insert into initializations \(hash, status\)
        values \('($hash)', 'running'\)
        on conflict \(hash\) do nothing
        returning 1 as dummy
      \)
    select
      case when exists\(select 1 from insert_new\)
             or exists\(select 1 from update_failed\) then 'true'
           else 'false'
      end as acquired,
      case when exists\(select 1 from insert_new\)
             or exists\(select 1 from update_failed\) then 'false'
           else coalesce\(
             \(select 'true' from initializations
              where hash = '($hash)' and status = 'completed'\),
             'false'
           \)
      end as completed,
      coalesce\(\(select type from update_failed\), ''\) as failure_type,
      coalesce\(\(select name from update_failed\), ''\) as failure_name
  "

  let output = retry "Taking the lock of the init" $retries {
    (
      timeout $"($retries.timeout)s"
        psql -d __toh_initialization -t -A -F '|' -c $sql
    ) | complete
  }

  let parts = $output.stdout | str trim | split row "|"
  let acquired = $parts.0 == "true"
  let failure = if $acquired and $parts.2 != "" {
    print $"The lock is taken, to resume the init from ($parts.2) ($parts.3)"
    { type: $parts.2, name: $parts.3 }
  } else {
    null
  }

  {
    acquired: $acquired
    completed: ($parts.1 == "true")
    failure: $failure
  }
}

def "wait for init" [] {
  let waiting = {
    attempts: ($wait_timeout // $retries.delay)
    delay: $retries.delay
  }
  retry $"Waiting for another machine to finish the init of '($hash)'" $waiting {
    (
      timeout $"($script_timeout)s"
        psql -d __toh_initialization -t -c $"
          select hash
          from initializations
          where hash = '($hash)'
          and status = 'completed'
        "
    ) | complete
  } --until { |output|
    $output.exit_code == 0 and ($output.stdout | str trim) == $hash
  } | ignore
}

def "record success" [] {
  retry "Recording that the init is done" $retries {
    (
      timeout $"($script_timeout)s"
        psql
          -d __toh_initialization
          --set=ON_ERROR_STOP=on
          -c $"
            insert into initializations \(hash, status\)
            values \('($hash)', 'completed'\)
            on conflict \(hash\) do update set status = 'completed', timestamp = now\(\);
          "
    ) | complete
  } | ignore
}

def "record failure" [type: string, name: string] {
  retry $"Recording that the init failed at ($type) ($name)" $retries {
    (
      timeout $"($script_timeout)s"
        psql
          -d __toh_initialization
          --set=ON_ERROR_STOP=on
          -c $"
            insert into initializations \(hash, status, type, name\)
            values \('($hash)', 'failed', '($type)', '($name)'\)
            on conflict \(hash\) do update set status = 'failed', type = '($type)', name = '($name)';
          "
    ) | complete
  } | ignore
}

def "apply sql" [from?: string] {
  for script in (steps from $sql_scripts $from) {
    step sql $script.name {
      (
        timeout $"($script_timeout)s"
          psql --set=ON_ERROR_STOP=on -f $script.path
      ) | complete
    }
  }
}

def "apply systemd" [from?: string] {
  for unit in (steps from $systemd_units $from) {
    step systemd $unit.name {
      (timeout $"($script_timeout)s" systemctl start $unit.unit) | complete
    }
  }
}

def "apply nushell" [from?: string] {
  for script in (steps from $nushell_scripts $from) {
    step nushell $script.name {
      (timeout $"($script_timeout)s" nu $script.path) | complete
    }
  }
}

# Runs one step of the init of the apps, and records where the init failed
# when it does, so the next run resumes from there
def step [type: string, name: string, task: closure] {
  try {
    retry $"Running the ($type) step ($name)" $retries $task | ignore
  } catch { |error|
    record failure $type $name
    error make { msg: $error.msg }
  }
}

# The steps from the one named, or all of them when no name is given
def "steps from" [steps: list, name?: string] {
  if $name == null {
    $steps
  } else {
    $steps | skip until { $in.name == $name }
  }
}
