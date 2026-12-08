{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-email-maddy = selfLib.test.contract.implementation {
    capability = "email";
    implementation = "maddy";
    server = {
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.leasing.enable = true;
      toh.capabilities.database.enable = true;
      toh.capabilities.s3.enable = true;
      toh.capabilities.ldap.enable = true;
      toh.capabilities.email.enable = true;
    };
    test = {
      # NOTE: a search of the mail now and then hangs for 30 seconds after a
      # freeze, see the to-do list, which takes a little longer than the
      # budget of its tier; 2026-12-08 freeze ran out of it in the checks
      # after the last freeze
      toh.test.faults.globalTimeout = 900;

      toh.test.contracts.email.redundant = selfLib.test.redundant.patroni;
    };
  };

  self.lib.test.faultTests.contracts-email-maddy = {
    toh.test.contracts.email = {
      enable = true;
      implementation.maddy = { };
    };
  };
}
