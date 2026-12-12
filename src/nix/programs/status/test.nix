{ selfLib, ... }:

{
  # NOTE: one machine with two backends of the test's own, one that answers,
  # sshd with its greeting, and one with nothing behind its port, and a unit
  # that fails, so the status shows each kind of trouble
  self.nixosTests.services-cli-status = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    containers.machine = {
      toh.programs.cli.enable = true;
      toh.capabilities.shell.enable = true;

      toh.meta.ports.tcp.register."8999" = "status-down";

      toh.meta.backends.status-ssh = {
        endpoint.tcp.port = "openssh";
        health.endpoint.tcp = {
          port = "openssh";
          packets = [ { expect = "SSH"; } ];
        };
      };

      toh.meta.backends.status-down = {
        endpoint.http.port = "status-down";
        health.endpoint.http = {
          port = "status-down";
          path = "/health";
        };
      };

      systemd.services.status-broken = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.Type = "oneshot";
        script = "exit 1";
      };
    };
    toh.test.commands.suffix =
      { nodes, lib, ... }:
      let
        user = lib.escapeShellArg nodes.machine.toh.meta.user.user;
        service = name: ''.machines[0].services[] | select(.name == "${name}") | .healthy'';
      in
      ''
        machine.wait_for_unit("sshd.service", timeout=WAIT_UNIT)
        # NOTE: is-system-running fails when the state is not running, and
        # the driver runs commands with pipefail, so its output is compared
        machine.wait_until_succeeds(
          'test "$(systemctl is-system-running)" = degraded', timeout=WAIT_UNIT
        )
        machine.succeed("su - ${user} -c 'toh json status' > /root/status.json")
        machine.succeed("jq -e '.machines[0].reachable' /root/status.json")
        machine.succeed("jq -e '.machines[0].state == \"degraded\"' /root/status.json")
        machine.succeed(
          "jq -e '.machines[0].failed | index(\"status-broken.service\")'"
          " /root/status.json"
        )
        machine.succeed("""jq -e '${service "status-ssh"} == true' /root/status.json""")
        machine.succeed("""jq -e '${service "status-down"} == false' /root/status.json""")
        machine.succeed("jq -e '.alerts == null' /root/status.json")
      '';
  };
}
