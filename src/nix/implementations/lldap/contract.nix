{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-ldap-lldap = selfLib.test.contract.implementation {
    capability = "ldap";
    implementation = "lldap";
    server = {
      toh.services.etcd.enable = true;
      toh.services.coredns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.services.patroni.enable = true;
      toh.services.lldap.enable = true;
    };
    test.toh.test.contracts.ldap.redundant = selfLib.test.redundant.patroni;
  };

  self.lib.test.faultTests.contracts-ldap-lldap = {
    toh.test.contracts.ldap = {
      enable = true;
      implementation.lldap = { };
    };
  };
}
