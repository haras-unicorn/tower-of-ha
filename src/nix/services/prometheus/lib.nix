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
      toh.services.etcd.enable = true;
      toh.services.coredns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.services.node-exporter.enable = true;
      toh.services.prometheus.enable = true;
    };
  };
}
