{ selfLib, ... }:

{
  self.nixosTests.services-authelia = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module =
        { config, ... }:
        {
          toh.programs.cli.enable = true;
          toh.capabilities.proxy.enable = true;
          toh.capabilities.dns.enable = true;
          toh.capabilities.leasing.enable = true;
          toh.capabilities.database.enable = true;
          toh.capabilities.kv.enable = true;
          toh.capabilities.ldap.enable = true;
          toh.capabilities.s3.enable = true;
          toh.capabilities.email.enable = true;
          toh.capabilities.oidc.enable = true;
          toh.capabilities.oidc.apps.test = {
            user = "test";
            group = "test";
            redirectUris = [ "https://${config.toh.meta.machine.name}.${config.toh.meta.domains.node}" ];
          };
        };
    };

    toh.test.commands.perNode = [
      ''command_node.wait_until_succeeds("systemctl is-active toh-oidc-online.target", timeout=WAIT_STACK)''
      ''
        command_node.wait_until_succeeds("""
          curl -f https://authelia.service.toh/api/health | grep -q '"status":"OK"'
        """, timeout=WAIT_SETTLE)
      ''
    ];

    # NOTE: Authelia's own API logs a user in without a browser; the session
    # is in Valkey, so a login on one machine holds on every machine, and a
    # wrong password comes last, since Authelia bans a user after a few
    toh.test.commands.suffix = ''
      node1.succeed("TOH_CLI_LDAP_PASSWORD=testpass123 toh ldap user add tester tester@email.service.toh --display-name tester")
      session = node1.wait_until_succeeds("""
        curl -f -o /dev/null -c - \
          -H 'Content-Type: application/json' \
          -d '{"username":"tester","password":"testpass123"}' \
          https://authelia.service.toh/api/firstfactor \
          | awk '$6 == "authelia_session" { print $7 }' | grep .
      """, timeout=WAIT_SETTLE).strip()
      for node in [node1, node2, node3]:
        node.succeed(f"""
          curl -f -b 'authelia_session={session}' \
            https://authelia.service.toh/api/user/info \
            | grep -q '"display_name":"tester"'
        """)
      output = node1.succeed("""
        curl -s -o /dev/null -w '%{http_code}' \
          -H 'Content-Type: application/json' \
          -d '{"username":"tester","password":"wrong"}' \
          https://authelia.service.toh/api/firstfactor
      """)
      assert output == "401", output
    '';
  };
}
