{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-git-forgejo = selfLib.test.contract.implementation {
    capability = "git";
    implementation = "forgejo";
    server = {
      toh.programs.cli.enable = true;
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.database.enable = true;
      toh.capabilities.filesystem.enable = true;
      toh.capabilities.s3.enable = true;
      toh.capabilities.kv.enable = true;
      toh.capabilities.ldap.enable = true;
      toh.capabilities.email.enable = true;
      toh.capabilities.oidc.enable = true;
      toh.capabilities.git.enable = true;
    };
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
