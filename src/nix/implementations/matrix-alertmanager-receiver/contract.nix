{ selfLib, ... }:

{
  # NOTE: the bridges run on machines of their own, apart from the machines
  # of Alertmanager and Synapse, so they get nothing from either but what the
  # alerts and chat capabilities offer
  self.lib.test.testModules.contracts-alerts-chat-matrix-alertmanager-receiver =
    selfLib.test.contract.implementation
      {
        capability = "alerts-chat";
        implementation = "matrix-alertmanager-receiver";
        server = {
          toh.capabilities.alerts-chat.enable = true;
        };
        test = {
          toh.test.contracts.alerts-chat.servers = 2;

          toh.test.clusters.stack = {
            amount = 3;
            module = {
              imports = [
                selfLib.services.synapse.testServer
                selfLib.services.alertmanager.testServer
              ];

              # NOTE: the apps of the chat, the bridges and the client all log
              # in, more often than the default burst of logins per address
              # allows (see docs/todo.md)
              services.matrix-synapse.settings.rc_login.address = {
                per_second = 1000;
                burst_count = 1000;
              };
            };
          };
        };
      };

  self.nixosTests.contracts-alerts-chat-matrix-alertmanager-receiver = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.contracts.alerts-chat = {
      enable = true;
      implementation.matrix-alertmanager-receiver = { };
    };
  };
}
