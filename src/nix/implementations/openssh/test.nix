{ selfLib, ... }:

let
  cliCluster = {
    toh.test.clusters.node.amount = 2;
    # NOTE: not the default port of ssh, so the commands of the CLI only
    # pass when they take the port of the shell
    toh.test.clusters.node.module = {
      toh.programs.cli.enable = true;
      toh.capabilities.shell.enable = true;
      toh.services.openssh.port = 2222;
    };
    toh.test.commands.perNode = [
      ''
        command_node.wait_for_unit("sshd.service", timeout=WAIT_UNIT)
      ''
    ];
  };
in
{
  self.nixosTests.services-openssh = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    containers.machine = {
      toh.capabilities.shell.enable = true;
    };
    # NOTE: a client that offers no key is told which methods are left, and
    # with the settings of the module that is only publickey
    toh.test.commands.suffix = ''
      machine.wait_for_unit("sshd.service", timeout=WAIT_UNIT)
      machine.succeed("systemctl is-enabled sshd.service")
      machine.succeed("grep 'PermitRootLogin no' /etc/ssh/sshd_config")
      machine.succeed("grep 'PasswordAuthentication no' /etc/ssh/sshd_config")
      machine.succeed("grep 'KbdInteractiveAuthentication no' /etc/ssh/sshd_config")
      output = machine.succeed(
        "ssh -o BatchMode=yes -o PubkeyAuthentication=no"
        " -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
        " root@127.0.0.1 true 2>&1 || true"
      )
      assert "Permission denied (publickey)" in output, output
    '';
  };

  self.nixosTests.services-openssh-cli-command = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    imports = [ cliCluster ];
    toh.test.commands.suffix =
      { nodes, lib, ... }:
      ''
        node1.succeed("""
          su - ${lib.escapeShellArg nodes.node1.toh.meta.user.user} \
            -c 'toh shell command --machine node2 cat /etc/hostname 2>/dev/null' | \
            grep -q node2
        """)
        node2.succeed("""
          su - ${lib.escapeShellArg nodes.node2.toh.meta.user.user} \
            -c 'toh shell command --machine node1 cat /etc/hostname 2>/dev/null' | \
            grep -q node1
        """)
      '';
  };

  # NOTE: script gives the session a terminal of its own, and the CLI of the
  # tests runs in script mode unless told otherwise; what the shell prints for
  # the arithmetic differs from what is typed, so only the shell on the other
  # machine can print it
  self.nixosTests.services-openssh-cli-session = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    imports = [ cliCluster ];
    toh.test.commands.suffix =
      { nodes, lib, ... }:
      ''
        node1.succeed("""
          printf '%s\n' 'echo toh-$((6*7))' 'exit' | \
            su - ${lib.escapeShellArg nodes.node1.toh.meta.user.user} \
            -c "TERM=dumb TOH_CLI_INTERACTION=terminal script -qec 'toh shell --machine node2' /dev/null" | \
            grep -q toh-42
        """)
      '';
  };

  self.nixosTests.services-openssh-cli-copy = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    imports = [ cliCluster ];
    toh.test.commands.suffix =
      { nodes, lib, ... }:
      let
        copyTo = node: lib.escapeShellArg (node.toh.meta.user.home + "/hostname");
      in
      ''
        node1.succeed("""
          su - ${lib.escapeShellArg nodes.node1.toh.meta.user.user} \
            -c "toh shell copy node2:/etc/hostname ${copyTo nodes.node1} 2>/dev/null"
        """)
        node1.succeed("cat ${copyTo nodes.node1} | grep -q node2")
        node2.succeed("""
          su - ${lib.escapeShellArg nodes.node2.toh.meta.user.user} \
            -c "toh shell copy node1:/etc/hostname ${copyTo nodes.node2} 2>/dev/null"
        """)
        node2.succeed("cat ${copyTo nodes.node2} | grep -q node1")
      '';
  };
}
