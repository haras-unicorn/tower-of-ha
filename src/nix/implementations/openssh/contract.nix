{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-shell-openssh = selfLib.test.contract.implementation {
    capability = "shell";
    implementation = "openssh";
    server = {
      toh.capabilities.shell.enable = true;
    };
  };

  self.nixosTests.contracts-shell-openssh = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.shell = {
      enable = true;
      implementation.openssh = { };
    };
  };
}
