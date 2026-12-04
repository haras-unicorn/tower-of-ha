{
  self.lib.implementations.synapse = {
    capabilities = [ "chat" ];
    options = { };
  };

  self.lib.services.synapse = {
    /**
      A machine of the tests that serves Synapse.
    */
    testServer = {
      toh.services.etcd.enable = true;
      toh.services.coredns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.services.patroni.enable = true;
      toh.services.cephfs.enable = true;
      toh.services.valkey.enable = true;
      toh.services.synapse.enable = true;
    };
  };
}
