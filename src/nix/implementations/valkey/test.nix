{ selfLib, ... }:

{
  self.nixosTests.services-valkey = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.programs.cli.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.kv.enable = true;
      };
    };

    toh.test.commands.perNodeInCluster.node = [
      ''command_node.wait_until_succeeds("systemctl is-active toh-kv-online.target", timeout=WAIT_STACK)''
      ''command_node.wait_until_succeeds("toh kv --user valkey ping | grep -q 'PONG'", timeout=WAIT_UP)''
      ''command_node.wait_until_succeeds("toh kv --user valkey info replication | grep -qE '^(connected_slaves:2|master_link_status:up)'", timeout=WAIT_SETTLE)''
    ];
  };
}
