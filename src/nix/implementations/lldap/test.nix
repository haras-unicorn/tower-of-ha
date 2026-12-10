{ selfLib, ... }:

{
  self.nixosTests.services-lldap = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.programs.cli.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.leasing.enable = true;
        toh.capabilities.database.enable = true;
        toh.capabilities.ldap.enable = true;
      };
    };

    toh.test.commands.perNodeInCluster.node = [
      ''command_node.wait_until_succeeds("systemctl is-active toh-ldap-online.target", timeout=WAIT_STACK)''
      ''command_node.wait_until_succeeds("curl -f https://lldap.service.toh/health", timeout=WAIT_UP)''
      ''
        command_node.succeed("""
          toh ldap search '(uid=admin)' | grep -q 'dn: uid=admin'
        """)
      ''
      (
        node:
        let
          name = node.toh.meta.machine.name;
        in
        ''
          command_node.succeed("""
            TOH_CLI_LDAP_PASSWORD=testpass123 toh ldap user add user-${name} user-${name}@email.service.toh
          """)
        ''
      )
      (
        { machineList, ... }:
        builtins.map (
          other:
          let
            name = other.toh.meta.machine.name;
          in
          ''
            command_node.succeed("""
              toh ldap search '(uid=user-${name})' | grep -q 'dn: uid=user-${name}'
            """)
          ''
        ) machineList
      )
    ];
  };
}
