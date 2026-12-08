{ selfLib, ... }:

{
  # NOTE: the runners run on machines of their own, apart from the machines
  # of Forgejo, so they get nothing from Forgejo but what the git capability
  # offers
  self.lib.test.testModules.contracts-actions-forgejo-runner = selfLib.test.contract.implementation {
    capability = "actions";
    implementation = "forgejo-runner";
    server = {
      toh.capabilities.actions.enable = true;
    };
    test = {
      toh.test.contracts.actions.servers = 2;

      toh.test.clusters.git = {
        amount = 3;
        module = selfLib.services.forgejo.testServer;
      };
    };
  };

  self.nixosTests.contracts-actions-forgejo-runner = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.actions = {
      enable = true;
      implementation.forgejo-runner = { };
    };
  };
}
