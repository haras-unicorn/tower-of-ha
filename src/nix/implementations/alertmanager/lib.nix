{
  self.lib.implementations.alertmanager = {
    capabilities = [ "alerts" ];
    options = { };
  };

  self.lib.services.alertmanager = {
    /**
      A machine of the tests that serves Alertmanager.
    */
    testServer = {
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.metrics.enable = true;
      toh.capabilities.alerts.enable = true;
    };
  };
}
