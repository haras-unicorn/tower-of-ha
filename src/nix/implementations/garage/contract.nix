{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-s3-garage = selfLib.test.contract.implementation {
    capability = "s3";
    implementation = "garage";
    server = {
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.s3.enable = true;
    };
  };

  self.lib.test.faultTests.contracts-s3-garage = {
    toh.test.contracts.s3 = {
      enable = true;
      implementation.garage = { };
    };
  };
}
