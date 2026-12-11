{ selfLib, ... }:

{
  self.nixosTests.services-maddy = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = { config, ... }: {
        toh.programs.cli.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.leasing.enable = true;
        toh.capabilities.database.enable = true;
        toh.capabilities.s3.enable = true;
        toh.capabilities.ldap.enable = true;
        toh.capabilities.email.enable = true;

        toh.capabilities.email.apps.test = {
          user = config.toh.meta.user.user;
          group = config.toh.meta.user.group;
        };
      };
    };

    toh.test.commands.perNodeInCluster.node = [
      ''command_node.wait_until_succeeds("systemctl is-active toh-email-online.target", timeout=WAIT_STACK)''
      ''command_node.succeed("toh email --user maddy envelope list")''
    ];
  };
}
