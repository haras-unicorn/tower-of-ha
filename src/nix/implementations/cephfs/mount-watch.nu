let mounts = r#'{{{TOH_CEPHFS_MOUNT_WATCH_MOUNTS}}}'# | from json
let interval = r#'{{{TOH_CEPHFS_MOUNT_WATCH_INTERVAL}}}'# | into int | into duration --unit sec
let timeout = r#'{{{TOH_CEPHFS_MOUNT_WATCH_TIMEOUT}}}'#
let stop_timeout = r#'{{{TOH_CEPHFS_MOUNT_WATCH_STOP_TIMEOUT}}}'# | into int | into duration --unit sec
let fuse = r#'{{{TOH_CEPHFS_MOUNT_WATCH_FUSE}}}'# | from json
let fuse_exit_timeout = r#'{{{TOH_CEPHFS_FUSE_EXIT_TIMEOUT}}}'# | into int | into duration --unit sec

# Mounts every CephFS mount again whose client is gone, like one that the
# metadata servers evicted while the machine was cut off, and starts again
# what ran on it
def main [] {
  loop {
    for mount in $mounts {
      let probe = probe $mount.path
      if (gone $probe) {
        print $"($mount.path) fails: ($probe.stderr | str trim)"
        mount again $mount
      }
    }
    sleep $interval
  }
}

# Forces off every CephFS mount that does not answer in time, like the ones of
# the last machine of a cluster, which has no quorum left. What waits on such a
# mount waits in the kernel, where no signal reaches it, so without this it
# cannot stop, and neither can the machine. A mount that answers is left to
# unmount cleanly once what uses it stopped.
def "main stop" [] {
  let probes = $mounts | enumerate | each { |entry|
    let path = $entry.item.path
    let tag = $entry.index
    job spawn { do { ^ls --all $path } | complete | ignore; true | job send 0 --tag $tag }
    $entry.item | insert tag $tag
  }
  let deadline = (date now) + $stop_timeout
  for probe in $probes {
    if not (answers $probe.tag $deadline) {
      force off $probe.path
    }
  }
}

# NOTE: the probe runs in a job, because a probe of a mount that does not
# answer waits in the kernel, and so would the watch
def answers [tag: int, deadline: datetime] {
  let left = $deadline - (date now)
  let wait = if $left > 0sec { $left } else { 0sec }
  try { job recv --tag $tag --timeout $wait; true } catch { false }
}

# NOTE: a forced unmount aborts what waits on the mount, which then fails, so it
# can stop; ceph-fuse then still waits to close its session with the metadata
# servers, which it never can, so it gets some time and is killed after it
def "force off" [path: string] {
  print $"($path) does not answer, so it is forced off"
  do { ^umount --force $path } | complete | ignore
  if $fuse {
    for pid in (fuse daemons $path) {
      if not (exits $pid $fuse_exit_timeout) {
        print $"the ceph-fuse of ($path) does not exit, so it is killed"
        do { ^kill -KILL $pid } | complete | ignore
      }
    }
  }
}

# NOTE: ceph-fuse takes the mount point as an argument of its own
def "fuse daemons" [path: string] {
  do { ^pgrep --exact ceph-fuse } | complete | get stdout | lines
    | where { |pid|
      let arguments = try { open --raw $"/proc/($pid)/cmdline" | split row (char nul) } catch { [] }
      $path in $arguments
    }
}

def exits [pid: string, timeout: duration] {
  let deadline = (date now) + $timeout
  while ($"/proc/($pid)" | path exists) {
    if (date now) > $deadline {
      return false
    }
    sleep 1sec
  }
  true
}

# NOTE: the listing needs the metadata servers, unlike a statfs, which the
# monitors still answer for a client that the metadata servers evicted
def probe [path: string] {
  do { ^timeout $timeout ls --all $path } | complete
}

# NOTE: a client that is gone fails at once, with whatever error; a mount
# that only takes long, like while the metadata servers fail over, runs into
# the timeout and is left alone
def gone [probe: record<stdout: string, stderr: string, exit_code: int>] {
  let timed_out = 124
  $probe.exit_code != 0 and $probe.exit_code != $timed_out
}

# NOTE: the units that need the mount stop with it, and nothing starts them
# again, so the ones that ran are started again after it; a unit that runs
# only on the holder of a lease then comes back only on that holder
def "mount again" [mount: record<path: string, unit: string>] {
  print $"the client of ($mount.path) is gone, so it is mounted again"
  let running = ^systemctl list-dependencies --reverse --plain $mount.unit
    | lines
    | skip 1
    | each { |line| $line | str trim }
    | where { |unit| (do { ^systemctl is-active --quiet $unit } | complete).exit_code == 0 }
  do { ^umount --lazy $mount.path } | complete | ignore
  ^systemctl restart $mount.unit
  if not ($running | is-empty) {
    ^systemctl start ...$running
  }
}
