# NOTE: the faults of step 8, so every test breaks its machines the same way;
# what a test checks after a fault is in docs/design.md, under the decisions
# of 2026-11-25; the test driver runs this before the commands of a test, so
# a test calls fault_each, or a single fault like fault_kill

# NOTE: under names of their own, because the test commands may import the
# same modules, and the linter of the driver refuses that twice
import json as fault_json
import os as fault_os
import shlex as fault_shlex
import signal as fault_signal
import subprocess as fault_subprocess
import time as fault_time

# NOTE: a raw string, because JSON escapes every quote in it, so nothing in
# it can end the string early
fault_settings = fault_json.loads(r"""{{{TOH_FAULT_SETTINGS}}}""")

# NOTE: the tests per kind of fault name their kinds in this environment
# variable; the happy path sets none, so it runs no faults
fault_kinds = fault_json.loads(
  fault_os.environ.get(fault_settings["kindsVariable"], "[]")
)


def fault_kill(machine):
  with machine.nested("fault: the machine goes away at once"):
    fault_machines.kill(machine)


def fault_stop(machine):
  with machine.nested("fault: the machine shuts down cleanly"):
    fault_machines.stop(machine)


def fault_freeze(machine):
  with machine.nested("fault: the machine stops, like in a long pause"):
    fault_machines.freeze(machine)


def fault_thaw(machine):
  with machine.nested("fault: the machine runs again"):
    fault_machines.thaw(machine)


def fault_revive(machine):
  with machine.nested("fault: the machine comes back"):
    machine.start()


# NOTE: the cut drops everything between the machine and the others, also
# what is already connected, and leaves the rest of the network alone, so a
# client may still reach both sides
def fault_split(machine, others):
  with machine.nested("fault: the network splits the machine off"):
    machine.succeed(*fault_cut_rules("-I", others))


def fault_join(machine, others):
  with machine.nested("fault: the network split heals"):
    machine.succeed(*fault_cut_rules("-D", others))


def fault_cut_rules(action, others):
  rules = []
  for other in others:
    address = fault_settings["addresses"][other.name]
    rules.append(f"iptables {action} INPUT -s {address} -j DROP")
    rules.append(f"iptables {action} OUTPUT -d {address} -j DROP")
  return rules


# NOTE: redundant succeeds on a server once the service can lose any one
# server, and write and holds give the commands that write a value and that
# succeed only while the value is still there, which the client runs, or the
# reader where a client could answer from what it holds itself; a client
# that may only read has no write, and holds then checks what was there
# before the faults, with the value None; a test without a client of its own
# passes None, and then a server that is up writes and another checks; every
# value is checked again at the end, once the cluster is whole, so a write
# that a split off or frozen server took and lost later shows up; when
# something fails, the journals of the servers go into the log
def fault_each(client, servers, target, redundant, write, holds, reader=None):
  cluster = FaultCluster(
    client, servers, target, redundant, write, holds, reader
  )
  try:
    for name in fault_kinds:
      fault_rounds[name](cluster)
    cluster.wait_redundant()
    cluster.holds(servers)
  except Exception:
    fault_report(servers)
    raise


# NOTE: every write may fail a few times, because a server that was split off
# or frozen may still take its old role for a moment when it comes back, and
# only what was confirmed counts
class FaultCluster:
  def __init__(self, client, servers, target, redundant, write, holds, reader):
    self.client = client
    self.servers = servers
    self.target = target
    self.redundant = redundant
    self.write_command = write
    self.holds_command = holds
    self.reader = reader
    self.written = [] if write else [None]

  def write(self, value, up):
    if not self.write_command:
      return
    writer = self.client or up[0]
    writer.wait_until_succeeds(
      self.write_command(value), timeout=fault_settings["failoverTime"]
    )
    self.written.append(value)

  # NOTE: the cluster may take a write or two before it notices that it lost
  # the majority, like Valkey within its replica lag, so it has the failover
  # time to refuse two writes in a row; what it took anyway was confirmed,
  # and has to hold later
  def refuses(self, label, up):
    if not self.write_command:
      return
    deadline = fault_time.monotonic() + fault_settings["failoverTime"]
    attempt = 0
    refused = 0
    while refused < 2:
      if fault_time.monotonic() > deadline:
        raise FaultError(f"{label}: the cluster still takes writes")
      if self.attempt(f"{label}-{attempt}", up):
        refused = 0
      else:
        refused += 1
      attempt += 1

  # NOTE: one write that may be refused; a write that hangs counts as
  # refused, also one that hangs in the kernel, like on a mount without a
  # quorum, where even the kill of timeout does not end it and the driver
  # gives up on the command
  def attempt(self, value, up):
    writer = self.client or up[0]
    command = fault_shlex.quote(self.write_command(value))
    refuse_timeout = fault_settings["refuseTimeout"]
    try:
      status, _ = writer.execute(
        f"timeout --kill-after=5 {refuse_timeout}"
        f" bash -o pipefail -c {command}",
        timeout=refuse_timeout + 30,
      )
    except fault_subprocess.TimeoutExpired:
      return False
    if status != 0:
      return False
    self.written.append(value)
    return True

  def holds(self, up):
    checker = self.reader or self.client or up[-1]
    for value in self.written:
      checker.wait_until_succeeds(
        self.holds_command(value), timeout=fault_settings["failoverTime"]
      )

  def wait_up(self, server):
    server.wait_until_succeeds(
      f"systemctl is-active {self.target}",
      timeout=fault_settings["reviveTimeout"],
    )

  def wait_redundant(self):
    for server in self.servers:
      server.wait_until_succeeds(
        self.redundant, timeout=fault_settings["reviveTimeout"]
      )


# NOTE: every server gets the fault once, so the one that takes the writes
# does too, whichever it is; the next round waits until the cluster is
# redundant again, like a deploy has to before it restarts the next machine;
# least is how long the fault lasts at least, and lag how long the write
# during the fault waits
def fault_on_each_server(name, fault, heal, least=0, lag=0):
  def rounds(cluster):
    for server in cluster.servers:
      staying = [other for other in cluster.servers if other is not server]
      cluster.wait_redundant()
      cluster.write(f"before-{name}-{server.name}", staying)
      started = fault_time.monotonic()
      fault(server, staying)
      fault_time.sleep(lag)
      cluster.write(f"during-{name}-{server.name}", staying)
      cluster.holds(staying)
      fault_time.sleep(max(0, started + least - fault_time.monotonic()))
      heal(server, staying)
      cluster.wait_up(server)
      cluster.write(f"after-{name}-{server.name}", staying)
      cluster.holds(staying)

  return rounds


# NOTE: more than half of the servers go away at once, and the rest refuse
# writes rather than serve alone; once enough are back for a majority, writes
# work again
def fault_majority(cluster):
  servers = cluster.servers
  majority = len(servers) // 2 + 1
  lost = servers[:majority]
  staying = servers[majority:]
  back = lost[: majority - len(staying)]
  cluster.wait_redundant()
  cluster.write("before-majority", servers)
  for server in lost:
    fault_kill(server)
  cluster.refuses("during-majority", staying)
  for server in back:
    fault_revive(server)
  for server in back:
    cluster.wait_up(server)
  cluster.write("after-majority", staying + back)
  cluster.holds(staying + back)
  for server in lost[len(back) :]:
    fault_revive(server)
    cluster.wait_up(server)


# NOTE: the servers shut down one after the other, and the first misses what
# is written after it; then they boot one after the other, with that one
# first or last, and each runs a while before the next boots; without a
# majority they refuse writes; with one but not all, the service may still
# wait for the server that has the newest data, as Patroni waits for its last
# leader, and a write may be refused, but one that is confirmed shows that
# nothing old took over, because everything written holds; once all are
# back, writes work; a test without a client does not ask a minority, because
# a server that runs alone may never finish its boot, and the driver waits
# for that before any command
def fault_restart(cluster, oldest_first):
  servers = cluster.servers
  majority = len(servers) // 2 + 1
  cluster.wait_redundant()
  for index, server in enumerate(servers):
    if len(servers) - index >= majority:
      cluster.write(f"before-stop-{server.name}", servers[index:])
    fault_stop(server)
  booted = []
  for server in servers if oldest_first else list(reversed(servers)):
    fault_revive(server)
    booted.append(server)
    if len(booted) == len(servers):
      for up in booted:
        cluster.wait_up(up)
      cluster.write("after-restart", booted)
      cluster.holds(booted)
    elif len(booted) < majority:
      fault_time.sleep(fault_settings["aloneTime"])
      if cluster.client:
        cluster.refuses(f"alone-{server.name}", booted)
    else:
      fault_time.sleep(fault_settings["aloneTime"])
      if cluster.write_command and cluster.attempt(
        f"partly-{server.name}", booted
      ):
        cluster.holds(booted)


fault_rounds = {
  "kill": fault_on_each_server(
    "kill",
    lambda server, others: fault_kill(server),
    lambda server, others: fault_revive(server),
  ),
  "split": fault_on_each_server(
    "split",
    fault_split,
    fault_join,
    lag=fault_settings["splitLag"],
  ),
  "freeze": fault_on_each_server(
    "freeze",
    lambda server, others: fault_freeze(server),
    lambda server, others: fault_thaw(server),
    least=fault_settings["freezeTime"],
  ),
  "majority": fault_majority,
  "restart-oldest-first": lambda cluster: fault_restart(
    cluster, oldest_first=True
  ),
  "restart-oldest-last": lambda cluster: fault_restart(
    cluster, oldest_first=False
  ),
  "rolling": fault_on_each_server(
    "rolling",
    lambda server, others: fault_stop(server),
    lambda server, others: fault_revive(server),
  ),
}


# NOTE: the console of a container reaches the log only when it stops, so the
# journal of a server that still runs is read here; a server that is down or
# frozen does not answer in time; init and the processes that wait in the
# kernel, like on a mount that hangs, are read from outside, because they can
# hang what reads the journal too; every read catches any error, because the
# driver raises many kinds, and a report that fails would hide the failure of
# the test it reports on
def fault_report(servers):
  timeout = fault_settings["reportTimeout"]
  units = "".join(
    f" --unit {fault_shlex.quote(unit)}"
    for unit in fault_settings["reportUnits"]
  )
  for server in servers:
    # NOTE: a command on a machine that is down boots it
    if not server.is_up():
      print(f"{server.name} is down")
      continue
    try:
      stuck = "\n".join(fault_machines.stuck(server)) or "(none)"
    except Exception as error:  # noqa: BLE001
      stuck = f"(unknown: {error})"
    print(f"stuck processes of {server.name}:\n{stuck}")
    try:
      _, journal = server.execute(
        "journalctl --boot --no-pager"
        f" --lines {fault_settings['reportLines']}{units}",
        timeout=timeout,
      )
    except Exception as error:  # noqa: BLE001
      journal = f"(no journal: {error})"
    print(f"journal of {server.name}:\n{journal}")
    for command in fault_settings["reportCommands"]:
      try:
        _, output = server.execute(command, timeout=timeout)
      except Exception as error:  # noqa: BLE001
        output = f"(no output: {error})"
      print(f"{command} on {server.name}:\n{output}")


# NOTE: a vm has a kernel of its own, which the driver can crash and pause,
# and its processes are out of reach
class FaultVm:
  def kill(self, machine):
    machine.crash()

  def stop(self, machine):
    machine.shutdown()

  def freeze(self, machine):
    machine.send_monitor_command("stop")

  def thaw(self, machine):
    machine.send_monitor_command("cont")

  def stuck(self, machine):
    return []


class FaultContainer:
  # NOTE: containers have no crash() in the test driver, so the init of the
  # container gets SIGKILL from outside, which looks like a lost machine to
  # the others; a container can fail to stop, so the kill waits only so long
  # and then names the processes that are left and the ones that would
  # collect the init
  def kill(self, machine):
    init = machine.get_systemd_process
    namespace = fault_namespace(machine)
    fault_os.kill(init, fault_signal.SIGKILL)
    deadline = fault_time.monotonic() + fault_settings["shutdownTimeout"]
    while fault_left(namespace):
      if fault_time.monotonic() > deadline:
        left = "; ".join(fault_left(namespace))
        parents = "; ".join(fault_parents(init))
        raise FaultError(
          f"{machine.name} did not go away, left: {left}, parents: {parents}"
        )
      fault_time.sleep(1)
    machine.wait_for_shutdown()
    self.forget(machine)

  # NOTE: the shutdown() of the driver waits for the container with no end,
  # so this one asks systemd to power off and fails after stopTimeout, naming
  # the processes that are left and the units that still have a cgroup, since
  # a unit that waits for good may have no process left
  def stop(self, machine):
    namespace = fault_namespace(machine)
    init = machine.get_systemd_process
    machine.execute("systemctl --no-block poweroff")
    deadline = fault_time.monotonic() + fault_settings["stopTimeout"]
    while machine.process.poll() is None:
      if fault_time.monotonic() > deadline:
        left = "; ".join(fault_left(namespace))
        units = ", ".join(fault_units(init))
        raise FaultError(
          f"{machine.name} did not shut down, units: {units}, left: {left}"
        )
      fault_time.sleep(1)
    machine.wait_for_shutdown()
    self.forget(machine)

  # NOTE: a container has no monitor to pause it, so every process of it gets
  # SIGSTOP from outside until none of them runs, because a process may fork
  # while the others stop; zombies cannot stop and do not run; a process that
  # waits in the kernel stops only once it leaves it, which one that waits on
  # a FUSE mount whose daemon stopped never does, so once it got its SIGSTOP
  # it counts as stopped, because it stops before it runs again; a freeze
  # that still finds processes running after freezeTimeout fails and names
  # them
  def freeze(self, machine):
    namespace = fault_namespace(machine)
    deadline = fault_time.monotonic() + fault_settings["freezeTimeout"]
    signaled = set()
    running = fault_running(namespace, signaled)
    while running:
      if fault_time.monotonic() > deadline:
        left = "; ".join(
          fault_describe(pid, ["comm", "stat", "wchan"]) for pid in running
        )
        raise FaultError(f"{machine.name} did not stop, running: {left}")
      fault_signal_all(running, fault_signal.SIGSTOP)
      signaled.update(running)
      fault_time.sleep(0.1)
      running = fault_running(namespace, signaled)

  def thaw(self, machine):
    fault_signal_all(fault_pids(fault_namespace(machine)), fault_signal.SIGCONT)

  # NOTE: the driver keeps the pid of the init in a cached property, and what
  # the container told it about its boot in fields that its start() does not
  # reset, so both have to go, or a revive gets the pid of the dead init and
  # every command after it fails
  def forget(self, machine):
    machine.__dict__.pop("get_systemd_process", None)
    with machine._notify_lock:
      machine._notify_ready = False
      machine._notify_leader_pid = None

  def stuck(self, machine):
    init = machine.get_systemd_process
    return [
      fault_describe(pid, ["comm", "stat", "wchan", "stack"])
      for pid in fault_pids(fault_namespace(machine))
      if pid == init
      or fault_stat(pid)[:1] == ["D"]
      or "fuse" in fault_proc(pid, "wchan")
    ]


fault_machines = {"vm": FaultVm, "container": FaultContainer}[
  fault_settings["kind"]
]()


def fault_left(namespace):
  return [
    fault_describe(pid, ["comm", "stat", "wchan", "stack"])
    for pid in fault_pids(namespace)
  ]


def fault_parents(pid):
  parents = []
  parent = fault_parent(pid)
  while parent.isdigit() and int(parent) not in [0, fault_os.getpid()]:
    parents.append(fault_describe(parent, ["stat", "wchan"]))
    parent = fault_parent(parent)
  return parents


def fault_parent(pid):
  fields = fault_stat(pid)
  return fields[1] if len(fields) > 1 else ""


def fault_units(init):
  try:
    with open(f"/proc/{init}/cgroup") as cgroup:
      path = cgroup.read().strip().split("::", 1)[1]
  except (OSError, IndexError):
    return ["(no cgroup)"]
  root = fault_os.path.dirname(f"/sys/fs/cgroup{path}")
  units = []
  for directory, _, files in fault_os.walk(root):
    name = fault_os.path.basename(directory)
    if "cgroup.procs" not in files or "." not in name:
      continue
    try:
      with open(f"{directory}/cgroup.procs") as procs:
        count = len(procs.read().split())
    except OSError:
      count = "?"
    units.append(f"{name} ({count})")
  return units


def fault_running(namespace, signaled):
  return [
    pid
    for pid in fault_pids(namespace)
    if not fault_stopped(fault_state(pid), pid in signaled)
  ]


def fault_stopped(state, signaled):
  return state in ["T", "t", "Z", "X", ""] or (state == "D" and signaled)


def fault_signal_all(pids, signal):
  for pid in pids:
    try:
      fault_os.kill(pid, signal)
    except ProcessLookupError:
      continue


def fault_state(pid):
  fields = fault_stat(pid)
  return fields[0] if fields else ""


def fault_namespace(machine):
  return fault_os.readlink(f"/proc/{machine.get_systemd_process}/ns/pid")


def fault_pids(namespace):
  pids = []
  for pid in fault_os.listdir("/proc"):
    if not pid.isdigit():
      continue
    try:
      if fault_os.readlink(f"/proc/{pid}/ns/pid") == namespace:
        pids.append(int(pid))
    except OSError:
      continue
  return pids


# NOTE: what the faults name a process by in their errors and reports: its
# pid and the files of /proc that are asked for, each on one line
def fault_describe(pid, names):
  return " ".join([str(pid)] + [fault_proc(pid, name) for name in names])


def fault_stat(pid):
  return fault_proc(pid, "stat").rsplit(")", 1)[-1].split()


def fault_proc(pid, name):
  try:
    with open(f"/proc/{pid}/{name}") as entry:
      return " ".join(entry.read().split())
  except OSError as error:
    return f"({name}: {error.strerror})"


class FaultError(Exception):
  """A fault that did not happen, or a cluster that did not take it."""
