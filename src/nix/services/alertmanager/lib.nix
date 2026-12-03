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
      toh.services.etcd.enable = true;
      toh.services.coredns.enable = true;
      toh.services.envoy.enable = true;
      toh.services.prometheus.enable = true;
      toh.services.alertmanager.enable = true;
    };
  };
}
