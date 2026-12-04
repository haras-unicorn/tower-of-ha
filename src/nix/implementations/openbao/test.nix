{ selfLib, ... }:

{
  self.nixosTests.services-openbao = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node.amount = 3;
    toh.test.clusters.node.module = {
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.leasing.enable = true;
      toh.capabilities.secrets.enable = true;
      toh.capabilities.database.enable = true;
    };

    toh.test.commands.enable = true;
    toh.test.commands.perNode = [
      ''command_node.wait_until_succeeds("systemctl is-active openbao.service", timeout=180)''
      ''command_node.wait_until_succeeds("systemctl is-active openbao-initialization.service", timeout=180)''
      ''
        command_node.wait_until_succeeds("""
          [ "$(systemctl show -p ActiveState --value openbao-fetch-token.service)" = inactive ]
        """, timeout=180)
        command_node.succeed("! systemctl is-failed openbao-fetch-token.service")
      ''
    ];
  };
}
