{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-s3-garage = selfLib.test.contract.implementation {
    capability = "s3";
    implementation = "garage";
    server = {
      toh.services.coredns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.services.garage.enable = true;
    };
  };

  self.lib.test.faultTests.contracts-s3-garage = {
    toh.test.contracts.s3 = {
      enable = true;
      implementation.garage = { };
    };
  };
}
