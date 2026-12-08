{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-git-forgejo = selfLib.test.contract.implementation {
    capability = "git";
    implementation = "forgejo";
    server = selfLib.services.forgejo.testServer;
    # NOTE: the repositories are on CephFS and the rest is in Patroni, and
    # Forgejo is only healthy while its cache in Valkey answers
    test =
      { machines, ... }:
      {
        toh.test.contracts.git.redundant = builtins.concatStringsSep " && " [
          selfLib.test.redundant.patroni
          selfLib.test.redundant.cephfs
          (selfLib.test.redundant.valkey machines)
        ];
        toh.test.faults.failoverDelay = selfLib.test.failoverDelay.cephfs machines;
      };
  };

  self.lib.test.faultTests.contracts-git-forgejo = {
    toh.test.contracts.git = {
      enable = true;
      implementation.forgejo = { };
    };
  };
}
