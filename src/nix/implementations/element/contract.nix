{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-webchat-element = selfLib.test.contract.implementation {
    capability = "webchat";
    implementation = "element";
    server = {
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.webchat.enable = true;
    };
  };

  self.nixosTests.contracts-webchat-element = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.webchat = {
      enable = true;
      implementation.element = { };
    };
  };
}
