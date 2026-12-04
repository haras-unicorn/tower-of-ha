{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-metrics-prometheus = selfLib.test.contract.implementation {
    capability = "metrics";
    implementation = "prometheus";
    server = selfLib.services.prometheus.testServer;
  };

  self.nixosTests.contracts-metrics-prometheus = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.metrics = {
      enable = true;
      implementation.prometheus = { };
    };
  };
}
