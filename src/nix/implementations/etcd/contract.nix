{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-leasing-etcd = selfLib.test.contract.implementation {
    capability = "leasing";
    implementation = "etcd";
    server = {
      toh.capabilities.proxy.enable = true;
      toh.capabilities.leasing.enable = true;
    };
  };

  self.nixosTests.contracts-leasing-etcd = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.leasing = {
      enable = true;
      implementation.etcd = { };
    };
  };
}
