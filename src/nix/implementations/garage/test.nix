{ selfLib, ... }:

{
  self.nixosTests.services-garage = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.programs.cli.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.s3.enable = true;
      };
    };

    toh.test.commands.perNodeInCluster.node = [
      ''command_node.wait_until_succeeds("systemctl is-active toh-s3-online.target", timeout=WAIT_STACK)''
      ''command_node.succeed("toh s3 --user admin ls s3://admin")''
      (
        node:
        let
          name = node.toh.meta.machine.name;
        in
        [
          ''command_node.succeed("echo ${name} > ${name}-up")''
          ''command_node.succeed("toh s3 --user admin put ${name}-up s3://admin/${name}")''
        ]
      )
      (
        { machineList, ... }:
        builtins.concatMap (
          node:
          let
            name = node.toh.meta.machine.name;
          in
          [
            ''command_node.succeed("toh s3 --user admin get s3://admin/${name} ${name}-down")''
            ''command_node.succeed("cat ${name}-down | grep -q ${name}")''
          ]
        ) machineList
      )
    ];
  };
}
