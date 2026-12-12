{ selfLib, ... }:

let
  capabilities = {
    toh.capabilities.dns.enable = true;
    toh.capabilities.proxy.enable = true;
    toh.capabilities.leasing.enable = true;
    toh.capabilities.secrets.enable = true;
    toh.capabilities.database.enable = true;
  };

  tokenChecks = [
    ''command_node.wait_until_succeeds("systemctl is-active openbao.service", timeout=WAIT_STACK)''
    ''command_node.wait_until_succeeds("systemctl is-active openbao-initialization.service", timeout=WAIT_STACK)''
    ''
      command_node.wait_until_succeeds("""
        [ "$(systemctl show -p ActiveState --value openbao-fetch-token.service)" = inactive ]
      """, timeout=WAIT_STACK)
      command_node.succeed("! systemctl is-failed openbao-fetch-token.service")
    ''
  ];
in
{
  self.nixosTests.services-openbao = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node.amount = 3;
    toh.test.clusters.node.module = capabilities;

    toh.test.commands.enable = true;
    toh.test.commands.perNode = tokenChecks;
  };

  # NOTE: the admin of LLDAP is in its admin group, so it logs in with the
  # admin policy, and bao finds the token the CLI kept
  self.nixosTests.services-openbao-login = selfLib.test.makeNixosTest (
    { machines, ... }:
    let
      node = machines.node1;
      adminPassword = node.toh.meta.sops.secrets."lldap-admin-pass".path;
      address = selfLib.endpoints.endpoint.toUrl node.toh.meta.proxies.secrets.endpoint { };
    in
    {
      toh.test.tier = 1;
      toh.test.clusters.node.amount = 3;
      toh.test.clusters.node.module =
        { pkgs, ... }:
        {
          imports = [ capabilities ];
          toh.capabilities.ldap.enable = true;
          toh.programs.cli.enable = true;
          environment.systemPackages = [ pkgs.openbao ];
        };

      toh.test.commands.enable = true;
      toh.test.commands.suffix = ''
        node1.wait_until_succeeds("systemctl is-active openbao-initialization.service", timeout=WAIT_STACK)
        node1.wait_until_succeeds(
          "TOH_CLI_LOGIN_PASSWORD=\"$(cat ${adminPassword})\""
          " toh json login --user admin"
          " | grep -F '\"admin\"'",
          timeout=WAIT_STACK,
        )
        node1.succeed("BAO_ADDR=${address} bao token lookup | grep -F admin")
      '';
    }
  );

  # NOTE: the init of node1 fails halfway, after OpenBao is initialized,
  # because the password of the admin is gone, and resumes once it is back
  self.nixosTests.services-openbao-resume = selfLib.test.makeNixosTest (
    { machines, ... }:
    let
      savedRoot = machines.node1.toh.capabilities.secrets.files.root;
      adminPassword = machines.node1.toh.meta.sops.secrets."openbao-admin-pass".path;
    in
    {
      toh.test.tier = 2;
      toh.test.clusters.node.amount = 3;
      toh.test.clusters.node.module =
        { lib, ... }:
        {
          imports = [ capabilities ];

          # NOTE: the test starts the init itself, once it broke it
          systemd.services.openbao-initialization.wantedBy = lib.mkForce [ ];
        };

      toh.test.commands.enable = true;
      toh.test.commands.prefix = ''
        node1.wait_for_unit("openbao.service", timeout=WAIT_STACK)
        node1.succeed("mv ${adminPassword} ${adminPassword}.away")
        node1.fail("systemctl start openbao-initialization.service")
        node1.succeed("test -e ${savedRoot}")

        node1.succeed("systemctl stop openbao-initialization.service")
        node1.succeed("mv ${adminPassword}.away ${adminPassword}")
        node1.succeed("systemctl start openbao-initialization.service")
        node1.succeed("! test -e ${savedRoot}")

        node2.succeed("systemctl start openbao-initialization.service")
        node3.succeed("systemctl start openbao-initialization.service")
      '';
      toh.test.commands.perNode = tokenChecks;
    }
  );
}
