{ selfLib, ... }:

let
  statusTlsPort = 8999;

  # NOTE: `toh json status` shows one line per output, which jq gathers into
  # one document of the machines and the alerts, for the checks to read
  statusJson =
    user:
    "su - ${user} -c 'toh json status' | jq -s '"
    + ''{machines: map(select(.tag == "status-machine") | .record), ''
    + ''alerts: (map(select(.tag == "status-alerts") | .record) | first)}''
    + "' > /root/status.json";

  # NOTE: openssl answers every request with a page of its own, and only to a
  # client that shows a certificate the CA of the cluster signed
  statusTlsServer =
    { config, pkgs, ... }:
    let
      secrets = config.toh.meta.sops.secrets;
    in
    {
      toh.capabilities.shell.enable = true;
      toh.programs.pki.generateCa = true;

      toh.meta.ports.tcp.register.${builtins.toString statusTlsPort} = "status-tls";
      networking.firewall.allowedTCPPorts = [ statusTlsPort ];

      toh.meta.backends.status-https = {
        endpoint.https.port = "status-tls";
        health.endpoint.https = {
          port = "status-tls";
          path = "/";
        };
      };

      toh.meta.backends.status-tls = {
        endpoint.tcp = {
          port = "status-tls";
          layer7Protocol = "tcp";
          sslTermination = "passthrough";
        };
        health.endpoint.tcp = {
          port = "status-tls";
          ssl = true;
          packets = [
            {
              send = "GET / HTTP/1.0\r\n\r\n";
              expect = "HTTP/1.0 200";
            }
          ];
        };
      };

      toh.meta.sops.secrets = selfLib.programs.pki.sopsSecrets {
        name = "status-tls";
        ca = "status-tls-ca";
      };

      toh.meta.cryl.machine = [
        {
          status-tls = {
            generations = [
              (selfLib.programs.pki.tlsLeaf {
                name = "status-tls";
                commonName = "status-tls";
                sans = [
                  config.toh.meta.network.ip
                  "localhost"
                ];
              })
            ];
          };
        }
      ];

      systemd.services.status-tls = {
        wantedBy = [ "multi-user.target" ];
        requires = [ "toh-secrets-initialized.target" ];
        after = [ "toh-secrets-initialized.target" ];
        serviceConfig.ExecStart = builtins.concatStringsSep " " [
          "${pkgs.openssl}/bin/openssl s_server -www"
          "-accept ${builtins.toString statusTlsPort}"
          "-cert ${secrets."status-tls-public".path}"
          "-key ${secrets."status-tls-private".path}"
          "-CAfile ${secrets."status-tls-ca".path}"
          "-Verify 1 -verify_return_error"
        ];
      };
    };
in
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
        machine.succeed("""${statusJson user}""")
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

  # NOTE: the cluster of the alerts contract, whose client fires an alert that
  # never stops; every server serves a page over TLS that wants a certificate
  # of the client, checked once over HTTPS and once over TCP, and server3 does
  # not answer over ssh
  self.nixosTests.services-cli-status-cluster = selfLib.test.makeNixosTest (
    { lib, machines, ... }:
    let
      user = lib.escapeShellArg machines.client.toh.meta.user.user;
      server = name: ''.machines[] | select(.name == "${name}")'';
      service =
        machine: name: ''${server machine} | .services[] | select(.name == "${name}") | .healthy'';
    in
    {
      toh.test.tier = 1;

      toh.test.contracts.alerts = {
        enable = true;
        implementation.alertmanager = { };
        server = statusTlsServer;
      };

      containers.client = {
        toh.programs.cli.enable = true;
        toh.capabilities.shell.enable = true;
      };

      toh.test.commands.suffix = ''
        for server in [server1, server2, server3]:
          server.wait_for_unit("sshd.service", timeout=WAIT_UNIT)
          server.wait_for_unit("status-tls.service", timeout=WAIT_UNIT)
        server3.succeed("systemctl stop sshd.service")

        client.wait_until_succeeds(
          """${statusJson user}"""
          """ && jq -e '.alerts.firing | any(.name == "TohContract")'"""
          " /root/status.json",
          timeout=WAIT_STACK,
        )
        client.succeed("jq -e '.alerts.problem == null' /root/status.json")
        client.succeed("""jq -e '${server "server1"} | .reachable' /root/status.json""")
        client.succeed("""jq -e '${server "server3"} | .reachable | not' /root/status.json""")
        client.succeed("""jq -e '${service "server1" "status-https"}' /root/status.json""")
        client.succeed("""jq -e '${service "server1" "status-tls"}' /root/status.json""")
        client.succeed("""jq -e '${service "server3" "status-tls"}' /root/status.json""")

        # NOTE: with the alerts down, the status still shows the machines and
        # says what is wrong with the alerts instead of failing
        for server in [server1, server2, server3]:
          server.succeed("systemctl stop alertmanager.service")
        client.succeed("""${statusJson user}""")
        client.succeed("jq -e '.alerts.problem != null' /root/status.json")
        client.succeed("jq -e '.alerts.firing == []' /root/status.json")
        client.succeed("""jq -e '${server "server1"} | .reachable' /root/status.json""")

        for server in [server1, server2, server3]:
          server.succeed("systemctl start alertmanager.service")
        server3.succeed("systemctl start sshd.service")
      '';
    }
  );
}
