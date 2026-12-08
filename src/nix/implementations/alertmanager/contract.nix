{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-alerts-alertmanager = selfLib.test.contract.implementation {
    capability = "alerts";
    implementation = "alertmanager";
    server = selfLib.services.alertmanager.testServer;
  };

  self.nixosTests.contracts-alerts-alertmanager = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.alerts = {
      enable = true;
      implementation.alertmanager = { };
    };
  };
}
