{
  self.lib.implementations.prometheus = {
    capabilities = [ "metrics" ];
    options = { };
  };

  self.lib.services.prometheus = {
    /**
      A machine of the tests that serves Prometheus.
    */
    testServer = {
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.services.node-exporter.enable = true;
      toh.capabilities.metrics.enable = true;
    };
  };
}
