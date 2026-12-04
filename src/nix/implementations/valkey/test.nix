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
      ''command_node.wait_until_succeeds("systemctl is-active toh-kv-online.target", timeout=300)''
      ''command_node.wait_until_succeeds("toh valkey valkey ping | grep -q 'PONG'", timeout=30)''
      ''command_node.wait_until_succeeds("toh valkey valkey info replication | grep -qE '^(connected_slaves:2|master_link_status:up)'", timeout=60)''
    ];
  };
}
