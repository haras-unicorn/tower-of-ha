{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-ldap-lldap = selfLib.test.contract.implementation {
    capability = "ldap";
    implementation = "lldap";
    server = {
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.database.enable = true;
      toh.capabilities.ldap.enable = true;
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
