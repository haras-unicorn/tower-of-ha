{ selfLib, ... }:

{
  self.nixosTests.services-element = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.capabilities.leasing.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.webchat.enable = true;

        # NOTE: Element only needs the address of the chat, so the test gives
        # it one instead of running Synapse
        toh.capabilities.chat.host = "synapse.service.toh";
      };
    };

    toh.test.commands.prefix = "import json";

    toh.test.commands.perNodeInCluster.node = [
      ''command_node.wait_for_unit("static-web-server.socket", timeout=WAIT_UNIT)''
      ''command_node.wait_until_succeeds("curl -sf https://element.service.toh/health", timeout=WAIT_STACK)''
      ''command_node.succeed("curl -sf https://element.service.toh/ | grep -F '<title>Element</title>' > /dev/null")''
      ''
        config = json.loads(command_node.succeed("curl -sf https://element.service.toh/config.json"))
        assert config["integrations_ui_url"] is None, config["integrations_ui_url"]
      ''
    ];
  };
}
