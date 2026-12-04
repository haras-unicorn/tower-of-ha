{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-oidc-authelia = selfLib.test.contract.implementation {
    capability = "oidc";
    implementation = "authelia";
    server = {
      toh.programs.cli.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.leasing.enable = true;
      toh.capabilities.database.enable = true;
      toh.capabilities.kv.enable = true;
      toh.capabilities.ldap.enable = true;
      toh.capabilities.s3.enable = true;
      toh.capabilities.email.enable = true;
      toh.capabilities.oidc.enable = true;
    };
    # NOTE: the clients are in Patroni and the sessions in Valkey
    test =
      { machines, ... }:
      {
        toh.test.contracts.oidc.redundant =
          "${selfLib.test.redundant.patroni} && ${selfLib.test.redundant.valkey machines}";
      };
  };

  self.lib.test.faultTests.contracts-oidc-authelia = {
    toh.test.contracts.oidc = {
      enable = true;
      implementation.authelia = { };
    };
  };
}
