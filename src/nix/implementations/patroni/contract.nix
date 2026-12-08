{ selfLib, ... }:

{
  # NOTE: succeeds on a server once Patroni can lose any one server, for the
  # redundant option of the contracts; only the synchronous standby may take
  # over, and Patroni names it a little after the cluster starts; in strict
  # synchronous mode the one that takes over commits nothing until another
  # replica streams from it, so every replica streams, and not one that still
  # rewinds after a fault
  self.lib.test.redundant.patroni =
    "patronictl list --format json | jq -e 'any(.[]; .Role == \"Sync Standby\" and .State == \"streaming\") and all(.[]; .Role == \"Leader\" or .State == \"streaming\")'";

  self.lib.test.testModules.contracts-database-patroni = selfLib.test.contract.implementation {
    capability = "database";
    implementation = "patroni";
    server = {
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.database.enable = true;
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
