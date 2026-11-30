# NOTE: the faults of step 8 as python helpers, so every test breaks its
# machines the same way; what a test checks after a fault is in
# docs/design.md, under the decisions of 2026-11-25

{
  lib,
  selfLib,
  config,
  ...
}:

let
  # NOTE: the tests per kind of fault name their kinds in this environment
  # variable, which the helpers read when the test starts; the happy path
  # sets none, so it runs no faults
  kindsVariable = "TOH_FAULT_KINDS";

  faultTier = 2;

  faultTestName = name: kind: "${name}-${kind}";

  # NOTE: a test per kind of fault evaluates no machines of its own; it runs
  # the driver of the happy path of its service, so every test of the service
  # shares one evaluation, with its kind in the environment and its own
  # global timeout; the build command is the one of the nixpkgs test run,
  # and the driver takes the last --config it gets, so this one wins over
  # the one its wrapper adds
  faultRun =
    name: kind:
    { hostPkgs, ... }:
    let
      happyPath = config.self.lib.${hostPkgs.stdenv.hostPlatform.system}.nixosTests.${name}.config;

      driverConfiguration = happyPath.hostPkgs.writers.writeJSON "driverConfiguration.json" (
        happyPath.driverConfiguration
        // {
          global_timeout = happyPath.toh.test.faults.globalTimeout;
        }
      );

      run = happyPath.hostPkgs.stdenv.mkDerivation (
        finalAttrs:
        let
          happyPathRun = happyPath.rawTestDerivationArg finalAttrs;
        in
        happyPathRun
        // {
          name = "${happyPathRun.name}-${kind}";
          ${kindsVariable} = builtins.toJSON [ kind ];
          buildCommand = ''
            mkdir -p $out
            export LOGFILE=/dev/null
            ${happyPath.driver}/bin/nixos-test-driver --config ${driverConfiguration} -o $out
          '';
          passthru.tier = faultTier;
        }
      );
    in
    {
      toh.test.tier = faultTier;
      test = lib.mkForce (
        lib.lazyDerivation {
          derivation = lib.asserts.checkAssertWarn happyPath.assertions happyPath.warnings run;
          passthru.tier = faultTier;
        }
      );
    };
in
{
  # NOTE: the faults fault_each makes, in the order it makes them; a
  # failure during recovery, a kill as soon as the cluster is redundant
  # again, has no kind of its own, because every round of kill already
  # waits for redundant and then kills the next server, which has to keep
  # what was written while the last one was down
  self.lib.test.faultKinds = [
    "kill"
    "split"
    "freeze"
    "majority"
    "restart-oldest-first"
    "restart-oldest-last"
    "rolling"
  ];

  # NOTE: test modules that run fault_each, by test name; every one becomes
  # a test without faults, the happy path, and a test per fault, like
  # contracts-share-samba-split, so a failure shows up without waiting for
  # the other faults, and one fault cannot leave something behind that
  # breaks the next; the tests per fault run the driver of the happy path,
  # so the machines of a service are evaluated once
  self.lib.test.faultTests = { };

  # NOTE: the tests that share one evaluation, from the name of a fault
  # test, so `dev test` evaluates them in one process; a function, because
  # the library forces every attribute set in it when it merges, and one
  # made from the fault tests would need the library to finish first
  self.lib.test.track = name: [ name ] ++ builtins.map (faultTestName name) selfLib.test.faultKinds;

  self.nixosTests = lib.concatMapAttrs (
    name: module:
    {
      ${name} = selfLib.test.makeNixosTest {
        imports = [ module ];
        toh.test.tier = 1;
        toh.test.faults.enable = true;
      };
    }
    // builtins.listToAttrs (
      builtins.map (kind: {
        name = faultTestName name kind;
        value = selfLib.test.makeNixosTest (faultRun name kind);
      }) selfLib.test.faultKinds
    )
  ) selfLib.test.faultTests;

  # NOTE: commands that succeed on a server once the service can lose any one
  # server, for the redundant option of the contracts, joined with && where
  # an implementation keeps its data in more than one of these
  self.lib.test.redundant = {
    # NOTE: only the synchronous standby may take over, and Patroni names it
    # a little after the cluster starts; in strict synchronous mode the one
    # that takes over commits nothing until another replica streams from it,
    # so every replica streams, and not one that still rewinds after a fault
    patroni = "patronictl list --format json | jq -e 'any(.[]; .Role == \"Sync Standby\" and .State == \"streaming\") and all(.[]; .Role == \"Leader\" or .State == \"streaming\")'";

    # NOTE: every monitor is in the quorum again, every placement group is
    # clean again, so all its copies are there, and a metadata server waits
    # to take over; a monitor can take a minute after a split to join, and
    # without it losing one more monitor loses the quorum
    cephfs = "ceph quorum_status | jq -e '(.quorum | length) == (.monmap.mons | length)' && ceph pg stat | grep -qE '^[0-9]+ pgs: [0-9]+ active[+]clean;' && ceph mds stat | grep -q up:standby";

    # NOTE: the primary streams to every other server, read from the
    # machines of a test; the CLI asks the primary through the proxy, from
    # whichever server, and Sentinel may promote a server that came back and
    # has not caught up yet, which then loses what it missed, so one replica
    # is not enough; a server that comes back as the old primary stays out of
    # the list until Sentinel turns it into a replica and it synced; needs
    # the toh CLI on the server
    valkey =
      machines:
      let
        servers = builtins.filter (machine: machine.toh.services.valkey.enable) (
          builtins.attrValues machines
        );
        replicas = builtins.toString (builtins.length servers - 1);
      in
      "test \"$(toh valkey valkey info replication | grep -cE '^slave[0-9]+:.*state=online')\" -eq ${replicas}";
  };

  # NOTE: seconds a service waits on purpose before it takes over, read from
  # the machines of a test, for the failoverDelay option of the faults
  self.lib.test.failoverDelay = {
    # NOTE: the monitors wait out their grace for a silent metadata server,
    # then the new one waits for the mount of the machine that went away
    cephfs =
      machines:
      let
        delays = builtins.map (
          machine:
          let
            cephfs = machine.toh.services.cephfs;
          in
          if cephfs.enable then cephfs.monitorDownGrace + cephfs.reconnectTimeout else 0
        ) (builtins.attrValues machines);
      in
      builtins.foldl' (longest: delay: if delay > longest then delay else longest) 0 delays;
  };

  self.lib.test.testModules.faults =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.faults;

      failoverTime = builtins.toString (cfg.failoverTimeout + cfg.failoverDelay);

      refuseTimeout = builtins.toString cfg.refuseTimeout;

      reportUnits = lib.concatMapStrings (unit: " --unit '${unit}'") cfg.reportUnits;

      # NOTE: tests that build their own network, like the VPN tests, give
      # their machines no address of the test network, and cannot split
      addresses =
        if config.toh.test.network.enable then
          builtins.mapAttrs (_: machine: machine.toh.meta.network.ip) machines
        else
          { };

      # NOTE: under names of their own, because the test commands may import
      # the same modules, and the linter refuses that twice
      imports = ''
        import json as fault_json
        import os as fault_os
        import shlex as fault_shlex
        import subprocess as fault_subprocess
        import time as fault_time
      '';

      kills.vm = ''
        def fault_kill(machine):
          with machine.nested("fault: the machine goes away at once"):
            machine.crash()

        def fault_stop(machine):
          with machine.nested("fault: the machine shuts down cleanly"):
            machine.shutdown()
      '';

      # NOTE: containers have no crash() in the test driver, so the init of
      # the container gets SIGKILL from outside, which looks like a lost
      # machine to the others; the driver keeps the pid of that init in a
      # cached property, which has to go so a revive finds the new one; a
      # container can fail to stop, so the kill waits only so long and then
      # names the processes that are left and the ones that would collect
      # the init
      kills.container = ''
        def fault_kill(machine):
          with machine.nested("fault: the machine goes away at once"):
            init = machine.get_systemd_process
            namespace = fault_namespace(machine)
            fault_os.kill(init, fault_signal.SIGKILL)
            deadline = fault_time.monotonic() + ${builtins.toString cfg.shutdownTimeout}
            while fault_left(namespace):
              if fault_time.monotonic() > deadline:
                left = "; ".join(fault_left(namespace))
                parents = "; ".join(fault_parents(init))
                raise Exception(
                  f"{machine.name} did not go away, left: {left}, parents: {parents}"
                )
              fault_time.sleep(1)
            machine.wait_for_shutdown()
            machine.__dict__.pop("get_systemd_process", None)

        def fault_left(namespace):
          return [
            " ".join([str(pid)] + [fault_proc(pid, name) for name in ["comm", "stat", "wchan", "stack"]])
            for pid in fault_pids(namespace)
          ]

        def fault_parents(pid):
          parents = []
          parent = fault_parent(pid)
          while parent.isdigit() and int(parent) not in [0, fault_os.getpid()]:
            parents.append(" ".join([parent] + [fault_proc(parent, name) for name in ["stat", "wchan"]]))
            parent = fault_parent(parent)
          return parents

        def fault_parent(pid):
          fields = fault_stat(pid)
          return fields[1] if len(fields) > 1 else ""

        # NOTE: the shutdown() of the driver waits for the container with no
        # end, so this one asks systemd to power off and fails after
        # stopTimeout, naming the processes that are left and the units that
        # still have a cgroup, since a unit that waits for good may have no
        # process left
        def fault_stop(machine):
          with machine.nested("fault: the machine shuts down cleanly"):
            namespace = fault_namespace(machine)
            init = machine.get_systemd_process
            machine.execute("systemctl --no-block poweroff")
            deadline = fault_time.monotonic() + ${builtins.toString cfg.stopTimeout}
            while machine.process.poll() is None:
              if fault_time.monotonic() > deadline:
                left = "; ".join(fault_left(namespace))
                units = ", ".join(fault_units(init))
                raise Exception(
                  f"{machine.name} did not shut down, units: {units}, left: {left}"
                )
              fault_time.sleep(1)
            machine.wait_for_shutdown()
            machine.__dict__.pop("get_systemd_process", None)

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
      '';

      freezes.vm = ''
        def fault_freeze(machine):
          with machine.nested("fault: the machine stops, like in a long pause"):
            machine.send_monitor_command("stop")

        def fault_thaw(machine):
          with machine.nested("fault: the machine runs again"):
            machine.send_monitor_command("cont")
      '';

      # NOTE: a container has no monitor to pause it, so every process of it
      # gets SIGSTOP from outside until none of them runs, because a process
      # may fork while the others stop; zombies cannot stop and do not run; a
      # process that waits in the kernel stops only once it leaves it, which
      # one that waits on a FUSE mount whose daemon stopped never does, so
      # once it got its SIGSTOP it counts as stopped, because it stops before
      # it runs again; a freeze that still finds processes running after
      # freezeTimeout fails and names them
      freezes.container = ''
        def fault_freeze(machine):
          with machine.nested("fault: the machine stops, like in a long pause"):
            namespace = fault_namespace(machine)
            deadline = fault_time.monotonic() + ${builtins.toString cfg.freezeTimeout}
            signaled = set()
            running = fault_running(namespace, signaled)
            while running:
              if fault_time.monotonic() > deadline:
                left = "; ".join(
                  " ".join([str(pid)] + [fault_proc(pid, name) for name in ["comm", "stat", "wchan"]])
                  for pid in running
                )
                raise Exception(f"{machine.name} did not stop, running: {left}")
              fault_signal_all(running, fault_signal.SIGSTOP)
              signaled.update(running)
              fault_time.sleep(0.1)
              running = fault_running(namespace, signaled)

        def fault_thaw(machine):
          with machine.nested("fault: the machine runs again"):
            fault_signal_all(fault_pids(fault_namespace(machine)), fault_signal.SIGCONT)

        def fault_running(namespace, signaled):
          return [
            pid for pid in fault_pids(namespace)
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
      '';

      # NOTE: what the kills and freezes of containers read from /proc
      processes.container = ''
        import signal as fault_signal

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

        def fault_stat(pid):
          return fault_proc(pid, "stat").rsplit(")", 1)[-1].split()

        def fault_proc(pid, name):
          try:
            with open(f"/proc/{pid}/{name}") as entry:
              return " ".join(entry.read().split())
          except OSError as error:
            return f"({name}: {error.strerror})"

        def fault_stuck(machine):
          init = machine.get_systemd_process
          return [
            " ".join([str(pid)] + fault_stat(pid)[:1] + [fault_proc(pid, name) for name in ["comm", "wchan", "stack"]])
            for pid in fault_pids(fault_namespace(machine))
            if pid == init or fault_stat(pid)[:1] == ["D"] or "fuse" in fault_proc(pid, "wchan")
          ]
      '';

      # NOTE: the processes of a vm are inside its own kernel, out of reach
      processes.vm = ''
        def fault_stuck(machine):
          return []
      '';
    in
    {
      options.toh.test.faults = {
        enable = lib.mkEnableOption ''
          the machines of a service whose faults are tested, with the short
          graces below; the happy path has them too, since the tests per
          fault run its driver
        '';

        globalTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = config.toh.test.budgets.${builtins.toString faultTier};
          defaultText = lib.literalExpression ''config.toh.test.budgets."${builtins.toString faultTier}"'';
          description = ''
            Seconds each test per fault may run for, its global timeout; the
            happy path keeps the global timeout of its tier
          '';
        };

        failoverTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = 120;
          description = ''
            Seconds a service has to answer again after a fault, without
            anyone doing anything; a test of a service sets its own
          '';
        };

        failoverDelay = lib.mkOption {
          type = lib.types.ints.unsigned;
          default = 0;
          description = ''
            Seconds a service waits on purpose before it takes over, like the
            graces of CephFS, which a failover gets on top of the timeout
          '';
        };

        splitLag = lib.mkOption {
          type = lib.types.ints.unsigned;
          default = 0;
          description = ''
            Seconds a server that was split off may still say yes to writes
            that it loses once the split heals, like a Valkey primary within
            its `replicaMaxLag`; the write during a split waits this long, so
            only writes the cluster promises to keep count. 0 for a service
            that refuses at once.
          '';
        };

        freezeTime = lib.mkOption {
          type = lib.types.ints.positive;
          default = 60;
          description = ''
            Seconds a frozen machine stays frozen at least, longer than the
            leases and graces of the services, so the others notice and take
            over before it runs again
          '';
        };

        freezeTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = 30;
          description = ''
            Seconds the processes of a frozen container have to stop; after
            that the test fails and names the processes that still run
          '';
        };

        reportLines = lib.mkOption {
          type = lib.types.ints.positive;
          default = 300;
          description = ''
            Lines of the journal of every server that go into the log when a
            check after a fault fails
          '';
        };

        reportUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = ''
            Units, or patterns of units, whose journal goes into the log when
            a check after a fault fails, so one that logs a lot does not
            push out the others; empty for the whole journal
          '';
        };

        reportCommands = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = ''
            Commands whose output goes into the log, from every server, when
            a check after a fault fails, for what the journal does not show
          '';
        };

        reportTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = 10;
          description = ''
            Seconds a server has to give its journal for the log, so one that
            is down or frozen does not hold the test up
          '';
        };

        shutdownTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = 60;
          description = ''
            Seconds a killed container has to stop; after that the test fails
            and names the processes that are left
          '';
        };

        stopTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = 180;
          description = ''
            Seconds a container has to shut down cleanly, in the restarts;
            after that the test fails and names the processes that are left
          '';
        };

        refuseTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = 20;
          description = ''
            Seconds a write may take without a majority before it counts as
            refused, since a refused write may hang rather than fail
          '';
        };

        aloneTime = lib.mkOption {
          type = lib.types.ints.positive;
          default = 30;
          description = ''
            Seconds the first machine of a restart runs alone before the next
            one boots, so it has the time to take over with its old data if
            it would
          '';
        };

        reviveTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = 300;
          description = ''
            Seconds a machine has, after it comes back, to boot and start its
            services again
          '';
        };

        cephfs = {
          monitorDownGrace = lib.mkOption {
            type = lib.types.ints.positive;
            default = 30;
            description = ''
              The `monitorDownGrace` of CephFS in a test with faults, shorter
              than the default, because every fault of every server waits it
              out once and a test has to fit its budget
            '';
          };

          reconnectTimeout = lib.mkOption {
            type = lib.types.ints.positive;
            default = 20;
            description = ''
              The `reconnectTimeout` of CephFS in a test with faults, shorter
              than the default for the same reason
            '';
          };
        };
      };

      # NOTE: the faults check that the cluster stays correct and not how
      # fast it fails over with the default timings, so a test with faults
      # shortens the graces it waits out on every fault
      config.defaults = lib.mkIf cfg.enable {
        toh.services.cephfs.monitorDownGrace = lib.mkDefault cfg.cephfs.monitorDownGrace;
        toh.services.cephfs.reconnectTimeout = lib.mkDefault cfg.cephfs.reconnectTimeout;
      };

      config.toh.test.commands.helpers = [
        imports
        processes.${config.toh.test.kind}
        kills.${config.toh.test.kind}
        freezes.${config.toh.test.kind}
        # NOTE: the JSON goes in as a JSON string, which python reads the
        # same way, so quotes in a report command cannot end it early
        ''
          fault_addresses = fault_json.loads(${builtins.toJSON (builtins.toJSON addresses)})
          fault_kinds = fault_json.loads(fault_os.environ.get("${kindsVariable}", "[]"))
          fault_report_commands = fault_json.loads(${builtins.toJSON (builtins.toJSON cfg.reportCommands)})

          def fault_revive(machine):
            with machine.nested("fault: the machine comes back"):
              machine.start()

          # NOTE: the cut drops everything between the machine and the
          # others, also what is already connected, and leaves the rest of
          # the network alone, so a client may still reach both sides
          def fault_split(machine, others):
            with machine.nested("fault: the network splits the machine off"):
              machine.succeed(*fault_cut_rules("-I", others))

          def fault_join(machine, others):
            with machine.nested("fault: the network split heals"):
              machine.succeed(*fault_cut_rules("-D", others))

          def fault_cut_rules(action, others):
            rules = []
            for other in others:
              address = fault_addresses[other.name]
              rules.append(f"iptables {action} INPUT -s {address} -j DROP")
              rules.append(f"iptables {action} OUTPUT -d {address} -j DROP")
            return rules

          # NOTE: redundant succeeds on a server once the service can lose
          # any one server, and write and holds give the commands that write
          # a value and that succeed only while the value is still there,
          # which the client runs, or the reader where a client could answer
          # from what it holds itself; a client that may only read has no
          # write, and holds then checks what was there before the faults,
          # with the value None; a test without a client of its own passes
          # None, and then a server that is up writes and another checks;
          # every value is checked again at the end, once the cluster is
          # whole, so a write that a split off or frozen server took and lost
          # later shows up; when something fails, the journals of the servers
          # go into the log
          def fault_each(client, servers, target, redundant, write, holds, reader=None):
            cluster = FaultCluster(client, servers, target, redundant, write, holds, reader)
            try:
              for name in fault_kinds:
                fault_rounds[name](cluster)
              cluster.wait_redundant()
              cluster.holds(servers)
            except Exception:
              fault_report(servers)
              raise

          # NOTE: every write may fail a few times, because a server that was
          # split off or frozen may still take its old role for a moment when
          # it comes back, and only what was confirmed counts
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
              writer.wait_until_succeeds(self.write_command(value), timeout=${failoverTime})
              self.written.append(value)

            # NOTE: the cluster may take a write or two before it notices
            # that it lost the majority, like Valkey within its replica lag,
            # so it has the failover time to refuse two writes in a row; what
            # it took anyway was confirmed, and has to hold later
            def refuses(self, label, up):
              if not self.write_command:
                return
              deadline = fault_time.monotonic() + ${failoverTime}
              attempt = 0
              refused = 0
              while refused < 2:
                if fault_time.monotonic() > deadline:
                  raise Exception(f"{label}: the cluster still takes writes")
                if self.attempt(f"{label}-{attempt}", up):
                  refused = 0
                else:
                  refused += 1
                attempt += 1

            # NOTE: one write that may be refused; a write that hangs counts
            # as refused, also one that hangs in the kernel, like on a mount
            # without a quorum, where even the kill of timeout does not end
            # it and the driver gives up on the command
            def attempt(self, value, up):
              writer = self.client or up[0]
              command = fault_shlex.quote(self.write_command(value))
              try:
                status, _ = writer.execute(
                  f"timeout --kill-after=5 ${refuseTimeout} bash -o pipefail -c {command}",
                  timeout=${refuseTimeout} + 30,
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
                checker.wait_until_succeeds(self.holds_command(value), timeout=${failoverTime})

            def wait_up(self, server):
              server.wait_until_succeeds(
                f"systemctl is-active {self.target}", timeout=${builtins.toString cfg.reviveTimeout}
              )

            def wait_redundant(self):
              for server in self.servers:
                server.wait_until_succeeds(self.redundant, timeout=${builtins.toString cfg.reviveTimeout})

          # NOTE: every server gets the fault once, so the one that takes the
          # writes does too, whichever it is; the next round waits until the
          # cluster is redundant again, like a deploy has to before it
          # restarts the next machine; least is how long the fault lasts at
          # least, and lag how long the write during the fault waits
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

          # NOTE: more than half of the servers go away at once, and the
          # rest refuse writes rather than serve alone; once enough are back
          # for a majority, writes work again
          def fault_majority(cluster):
            servers = cluster.servers
            majority = len(servers) // 2 + 1
            lost = servers[:majority]
            staying = servers[majority:]
            back = lost[:majority - len(staying)]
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
            for server in lost[len(back):]:
              fault_revive(server)
              cluster.wait_up(server)

          # NOTE: the servers shut down one after the other, and the first
          # misses what is written after it; then they boot one after the
          # other, with that one first or last, and each runs a while before
          # the next boots; without a majority they refuse writes; with one
          # but not all, the service may still wait for the server that has
          # the newest data, as Patroni waits for its last leader, and a
          # write may be refused, but one that is confirmed shows that
          # nothing old took over, because everything written holds; once
          # all are back, writes work; a test without a client does not ask
          # a minority, because a server that runs alone may never finish its
          # boot, and the driver waits for that before any command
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
                fault_time.sleep(${builtins.toString cfg.aloneTime})
                if cluster.client:
                  cluster.refuses(f"alone-{server.name}", booted)
              else:
                fault_time.sleep(${builtins.toString cfg.aloneTime})
                if cluster.write_command and cluster.attempt(f"partly-{server.name}", booted):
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
              lag=${builtins.toString cfg.splitLag},
            ),
            "freeze": fault_on_each_server(
              "freeze",
              lambda server, others: fault_freeze(server),
              lambda server, others: fault_thaw(server),
              least=${builtins.toString cfg.freezeTime},
            ),
            "majority": fault_majority,
            "restart-oldest-first": lambda cluster: fault_restart(cluster, oldest_first=True),
            "restart-oldest-last": lambda cluster: fault_restart(cluster, oldest_first=False),
            "rolling": fault_on_each_server(
              "rolling",
              lambda server, others: fault_stop(server),
              lambda server, others: fault_revive(server),
            ),
          }

          # NOTE: the console of a container reaches the log only when it
          # stops, so the journal of a server that still runs is read here; a
          # server that is down or frozen does not answer in time; init and
          # the processes that wait in the kernel, like on a mount that
          # hangs, are read from outside, because they can hang what reads
          # the journal too
          def fault_report(servers):
            for server in servers:
              # NOTE: a command on a machine that is down boots it
              if not server.is_up():
                print(f"{server.name} is down")
                continue
              try:
                stuck = "\n".join(fault_stuck(server)) or "(none)"
              except Exception as error:
                stuck = f"(unknown: {error})"
              print(f"stuck processes of {server.name}:\n{stuck}")
              try:
                _, journal = server.execute(
                  "journalctl --boot --no-pager --lines ${builtins.toString cfg.reportLines}${reportUnits}",
                  timeout=${builtins.toString cfg.reportTimeout},
                )
              except Exception as error:
                journal = f"(no journal: {error})"
              print(f"journal of {server.name}:\n{journal}")
              for command in fault_report_commands:
                try:
                  _, output = server.execute(command, timeout=${builtins.toString cfg.reportTimeout})
                except Exception as error:
                  output = f"(no output: {error})"
                print(f"{command} on {server.name}:\n{output}")
        ''
      ];
    };
}
