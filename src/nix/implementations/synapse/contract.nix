{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-chat-synapse = selfLib.test.contract.implementation {
    capability = "chat";
    implementation = "synapse";
    server = {
      imports = [ selfLib.services.synapse.testServer ];
      toh.programs.cli.enable = true;
    };
    # NOTE: the state is in Patroni and the media on CephFS, and the main
    # process and the workers talk through Valkey
    test =
      { machines, ... }:
      {
        # NOTE: a restart waits for Patroni, CephFS and Valkey to come back,
        # one after the other, which takes a little longer than the budget
        # of its tier; 2026-11-29 restart-oldest-last ran out of it only in
        # the checks after the faults
        toh.test.faults.globalTimeout = 900;

        toh.test.contracts.chat.redundant = builtins.concatStringsSep " && " [
          selfLib.test.redundant.patroni
          selfLib.test.redundant.cephfs
          (selfLib.test.redundant.valkey machines)
        ];
        toh.test.faults.failoverDelay = selfLib.test.failoverDelay.cephfs machines;
      };
  };

  self.lib.test.faultTests.contracts-chat-synapse = {
    toh.test.contracts.chat = {
      enable = true;
      implementation.synapse = { };
    };
  };
}
