{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-time-chronyd = selfLib.test.contract.implementation {
    capability = "time";
    implementation = "chronyd";
    server = {
      toh.services.chronyd.enable = true;
      toh.services.chronyd.serve = true;
    };
    test = {
      toh.test.ntp.enable = true;
    };
  };

  self.nixosTests.contracts-time-chronyd = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.time = {
      enable = true;
      implementation.chronyd = { };
    };
  };
}
