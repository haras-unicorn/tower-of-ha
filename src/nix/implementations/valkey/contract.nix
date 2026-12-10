{ selfLib, ... }:

{
  # NOTE: succeeds on a server once Valkey can lose any one server, for the
  # redundant option of the contracts: the primary streams to every other
  # server, read from the machines of a test; the CLI asks the primary
  # through the proxy, from whichever server, and Sentinel may promote a
  # server that came back and has not caught up yet, which then loses what it
  # missed, so one replica is not enough; a server that comes back as the old
  # primary stays out of the list until Sentinel turns it into a replica and
  # it synced; needs the toh CLI on the server
  self.lib.test.redundant.valkey =
    machines:
    let
      servers = builtins.filter (machine: machine.toh.services.valkey.enable) (
        builtins.attrValues machines
      );
      replicas = builtins.toString (builtins.length servers - 1);
    in
    "test \"$(toh kv --user valkey info replication | grep -cE '^slave[0-9]+:.*state=online')\" -eq ${replicas}";

  self.lib.test.testModules.contracts-kv-valkey = selfLib.test.contract.implementation {
    capability = "kv";
    implementation = "valkey";
    server = {
      toh.programs.cli.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.kv.enable = true;
    };
    test =
      { machines, ... }:
      let
        lags = builtins.map (
          machine:
          let
            valkey = machine.toh.services.valkey;
          in
          if valkey.enable then valkey.replicaMaxLag else 0
        ) (builtins.attrValues machines);
      in
      {
        toh.test.contracts.kv = {
          redundant = selfLib.test.redundant.valkey machines;
          replicationLag = builtins.foldl' (longest: lag: if lag > longest then lag else longest) 0 lags;
        };
      };
  };

  self.lib.test.faultTests.contracts-kv-valkey = {
    toh.test.contracts.kv = {
      enable = true;
      implementation.valkey = { };
    };
  };
}
