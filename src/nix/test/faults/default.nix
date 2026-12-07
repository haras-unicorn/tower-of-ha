# NOTE: the faults of step 8, whose Python is in faults.py, with the values
# of the test passed in as JSON; what a test checks after a fault is in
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

      # NOTE: tests that build their own network, like the VPN tests, give
      # their machines no address of the test network, and cannot split
      addresses =
        if config.toh.test.network.enable then
          builtins.mapAttrs (_: machine: machine.toh.meta.network.ip) machines
        else
          { };

      settings = {
        inherit kindsVariable addresses;
        kind = config.toh.test.kind;
        failoverTime = cfg.failoverTimeout + cfg.failoverDelay;
        inherit (cfg)
          refuseTimeout
          reviveTimeout
          aloneTime
          splitLag
          freezeTime
          freezeTimeout
          shutdownTimeout
          stopTimeout
          reportLines
          reportUnits
          reportCommands
          reportTimeout
          ;
      };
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
        (config.hostPkgs.harasPackages.renderMustacheText {
          name = "toh-test-faults";
          text = builtins.readFile ./faults.py;
          vars.TOH_FAULT_SETTINGS = builtins.toJSON settings;
        })
      ];
    };
}
