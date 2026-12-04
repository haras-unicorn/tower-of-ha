{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-dns-coredns = selfLib.test.contract.implementation {
    capability = "dns";
    implementation = "coredns";
    server = {
      toh.services.coredns.enable = true;
    };
  };

  self.nixosTests.contracts-dns-coredns = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.dns = {
      enable = true;
      implementation.coredns = { };
    };
  };
}
