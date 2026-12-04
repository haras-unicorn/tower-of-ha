{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-email-maddy = selfLib.test.contract.implementation {
    capability = "email";
    implementation = "maddy";
    server = {
      toh.services.coredns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.services.etcd.enable = true;
      toh.services.patroni.enable = true;
      toh.services.garage.enable = true;
      toh.services.lldap.enable = true;
      toh.services.maddy.enable = true;
    };
    test.toh.test.contracts.email.redundant = selfLib.test.redundant.patroni;
  };

  self.lib.test.faultTests.contracts-email-maddy = {
    toh.test.contracts.email = {
      enable = true;
      implementation.maddy = { };
    };
  };
}
