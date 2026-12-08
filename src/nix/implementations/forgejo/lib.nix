{
  self.lib.implementations.forgejo = {
    capabilities = [ "git" ];
    options = { };
  };

  self.lib.services.forgejo = {
    /**
      A machine of the tests that serves Forgejo, with everything it keeps
      its state in and logs in through.
    */
    testServer = {
      toh.programs.cli.enable = true;
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.database.enable = true;
      toh.capabilities.filesystem.enable = true;
      toh.capabilities.s3.enable = true;
      toh.capabilities.kv.enable = true;
      toh.capabilities.ldap.enable = true;
      toh.capabilities.email.enable = true;
      toh.capabilities.oidc.enable = true;
      toh.capabilities.git.enable = true;
    };
  };
}
