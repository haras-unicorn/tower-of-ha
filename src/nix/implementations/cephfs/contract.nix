{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-filesystem-cephfs = selfLib.test.contract.implementation {
    capability = "filesystem";
    implementation = "cephfs";
    server = {
      toh.capabilities.filesystem.enable = true;
    };
    test =
      { machines, ... }:
      {
        toh.test.contracts.filesystem.redundant = selfLib.test.redundant.cephfs;
        toh.test.faults.failoverDelay = selfLib.test.failoverDelay.cephfs machines;
      };
  };

  self.lib.test.faultTests.contracts-filesystem-cephfs = {
    toh.test.contracts.filesystem = {
      enable = true;
      implementation.cephfs = { };
    };
  };
}
