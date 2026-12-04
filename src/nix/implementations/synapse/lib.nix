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
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.database.enable = true;
      toh.capabilities.filesystem.enable = true;
      toh.capabilities.kv.enable = true;
      toh.capabilities.chat.enable = true;
    };
  };
}
