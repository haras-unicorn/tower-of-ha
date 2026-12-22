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

  # NOTE: the checkout of the deployment holds the sops files of the machines,
  # decrypted with the age key sops installed on each and encrypted again to a
  # master key the test makes, and a sops file of the cluster with a random
  # value; publish replaces a folder of a machine the cluster does not have,
  # and node2 then reads its age key from what publish wrote, with its own
  # token, as it does when it fetches its age key at boot
  self.nixosTests.services-openbao-publish = selfLib.test.makeNixosTest (
    { machines, ... }:
    let
      node = machines.node1;
      secrets = node.toh.capabilities.secrets;
      address = selfLib.endpoints.endpoint.toUrl node.toh.meta.proxies.secrets.endpoint { };
      adminPassword = node.toh.meta.sops.secrets."openbao-admin-pass".path;
      bao = "BAO_ADDR=${address} BAO_TOKEN=$(cat /root/token) bao";
      kv = "-mount=${secrets.keys.mount}";

      encrypt = name: ''
        ${name}.succeed(
          "SOPS_AGE_KEY_FILE=${machines.${name}.toh.meta.sops.secrets.${secrets.keys.age}.path}"
          " sops decrypt --output-type json ${machines.${name}.sops.defaultSopsFile}"
          " > /root/plain.json",
          f"sops encrypt --age {recipient} --output-type yaml /root/plain.json"
          " > /root/encrypted.yaml",
          "rm /root/plain.json",
        )
        encrypted = ${name}.succeed("cat /root/encrypted.yaml")
        node1.succeed(
          "cat > /root/deployment/${secrets.checkout.machines.${name}} << 'EOF'\n"
          + encrypted
          + "\nEOF"
        )
      '';
    in
    {
      toh.test.tier = 1;
      toh.test.clusters.node.amount = 3;
      toh.test.clusters.node.module =
        { pkgs, ... }:
        {
          imports = [ capabilities ];
          toh.programs.cli.enable = true;
          environment.systemPackages = [
            pkgs.age
            pkgs.git
            pkgs.openbao
            pkgs.sops
          ];
        };

      toh.test.commands.enable = true;
      toh.test.commands.suffix = ''
        node1.wait_until_succeeds("systemctl is-active openbao-initialization.service", timeout=WAIT_STACK)
        node1.succeed(
          "BAO_ADDR=${address} bao write -field=token"
          " auth/userpass/login/admin password=@${adminPassword} > /root/token",
          "${bao} kv put ${kv} ${secrets.keys.machines}/gone check=stale",
        )

        node1.succeed(
          "mkdir -p /root/deployment/${builtins.dirOf secrets.checkout.cluster}",
          "cd /root/deployment && git init --quiet",
          "age-keygen -o /root/master.txt",
        )
        recipient = node1.succeed("age-keygen -y /root/master.txt").strip()
        node1.succeed(
          "head -c 12 /dev/urandom | base64 > /root/cluster-check",
          "printf '{\"check\": \"%s\"}' \"$(cat /root/cluster-check)\" > /root/plain.json",
          f"sops encrypt --age {recipient} --output-type yaml /root/plain.json"
          " > /root/deployment/${secrets.checkout.cluster}",
          "rm /root/plain.json",
        )
        ${encrypt "node1"}
        ${encrypt "node2"}
        ${encrypt "node3"}

        # NOTE: without yes, publish asks first, and in a script nobody answers
        node1.fail(
          "cd /root/deployment"
          " && BAO_TOKEN=$(cat /root/token) toh secrets publish"
          " --master-key-path /root/master.txt"
        )
        node1.succeed(
          "cd /root/deployment"
          " && BAO_TOKEN=$(cat /root/token) toh yes secrets publish"
          " --master-key-path /root/master.txt"
        )

        node1.fail("${bao} kv metadata get ${kv} ${secrets.keys.machines}/gone")
        node1.succeed(
          "[ \"$(${bao} kv get ${kv} -field=check ${secrets.keys.cluster})\""
          " = \"$(cat /root/cluster-check)\" ]"
        )

        node2.wait_until_succeeds("test -s ${machines.node2.toh.capabilities.secrets.files.token}", timeout=WAIT_STACK)
        node2.succeed(
          "[ \"$(BAO_ADDR=${address}"
          " BAO_TOKEN=$(cat ${machines.node2.toh.capabilities.secrets.files.token})"
          " bao kv get ${kv} -field=${secrets.keys.age} ${secrets.keys.machines}/node2"
          " | tr -d '\\n')\""
          " = \"$(tr -d '\\n' < ${machines.node2.toh.meta.sops.secrets.${secrets.keys.age}.path})\" ]"
        )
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
