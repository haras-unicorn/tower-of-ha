{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-oidc-authelia = selfLib.test.contract.implementation {
    capability = "oidc";
    implementation = "authelia";
    server = {
      toh.programs.cli.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.services.coredns.enable = true;
      toh.services.etcd.enable = true;
      toh.services.patroni.enable = true;
      toh.services.valkey.enable = true;
      toh.services.lldap.enable = true;
      toh.services.garage.enable = true;
      toh.services.maddy.enable = true;
      toh.services.authelia.enable = true;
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
