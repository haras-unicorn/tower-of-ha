{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-database-patroni = selfLib.test.contract.implementation {
    capability = "database";
    implementation = "patroni";
    server = {
      toh.services.etcd.enable = true;
      toh.services.coredns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.services.patroni.enable = true;
    };
    test.toh.test.contracts.database.redundant = selfLib.test.redundant.patroni;
  };

  self.lib.test.faultTests.contracts-database-patroni = {
    toh.test.contracts.database = {
      enable = true;
      implementation.patroni = { };
    };
  };
}
