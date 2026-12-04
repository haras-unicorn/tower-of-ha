{ selfLib, ... }:

{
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
