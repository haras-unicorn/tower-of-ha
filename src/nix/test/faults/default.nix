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
