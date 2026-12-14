{ selfLib, ... }:

{
  self.nixosTests.services-patroni = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.capabilities.leasing.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.database.enable = true;
      };
    };

    toh.test.commands.perNodeInCluster.node = [
      ''command_node.wait_until_succeeds("systemctl is-active toh-database-online.target", timeout=WAIT_STACK)''
      (
        node:
        let
          url = selfLib.endpoints.endpoint.toUrl node.toh.meta.proxies.patroni.endpoint {
            path = "health";
          };
        in
        ''command_node.wait_until_succeeds("curl -f ${url}", timeout=WAIT_STACK)''
      )
      ''command_node.succeed("patronictl list")''
    ];
  };

  # NOTE: every step of the init adds its kind to the runs table, so the
  # table shows which steps ran, in what order and how often
  self.nixosTests.services-patroni-init = selfLib.test.makeNixosTest (
    { machineList, ... }:
    let
      first = builtins.head machineList;
      second = builtins.elemAt machineList 1;
      runs = ''toh database --user postgres --database postgres -t -A -c \"select string_agg(kind, ',' order by id) from init_runs\"'';
    in
    {
      toh.test.tier = 1;
      toh.test.clusters.node = {
        amount = 3;
        module =
          { config, pkgs, ... }:
          let
            env = config.toh.services.patroni.users.${selfLib.services.patroni.superusers.superuser}.env;
            unitScript = pkgs.writeText "init-check.nu" ''
              open --raw "${env}" | from toml | load-env
              psql -d postgres --set=ON_ERROR_STOP=on -c "insert into init_runs (kind) values ('systemd')"
            '';
          in
          {
            toh.programs.cli.enable = true;
            toh.capabilities.leasing.enable = true;
            toh.capabilities.dns.enable = true;
            toh.capabilities.proxy.enable = true;
            toh.capabilities.database.enable = true;

            toh.services.patroni.init = {
              sql.scripts = [
                {
                  init-check = ''
                    \c postgres
                    create table init_runs (id serial primary key, kind text);
                    insert into init_runs (kind) values ('sql');
                  '';
                }
              ];
              systemd.units = [ { init-check = "init-check.service"; } ];
              nushell.scripts = [
                {
                  init-check = ''
                    psql -d postgres --set=ON_ERROR_STOP=on -c "insert into init_runs (kind) values ('nushell')"
                  '';
                }
              ];
            };

            systemd.services.init-check = {
              path = [ config.services.patroni.postgresqlPackage ];
              script = "${pkgs.nushell}/bin/nu ${unitScript}";
              serviceConfig.Type = "oneshot";
            };
          };
      };

      toh.test.commands.perNodeInCluster.node = [
        ''command_node.wait_until_succeeds("systemctl is-active toh-database-online.target", timeout=WAIT_STACK)''
      ];

      toh.test.commands.suffix = ''
        output = ${first.toh.meta.machine.name}.succeed("${runs}")
        assert output.strip() == "sql,systemd,nushell", output
        output = ${first.toh.meta.machine.name}.succeed(
          "toh database --user postgres --database __toh_initialization -t -A -c 'select status from initializations'"
        )
        assert output.strip() == "completed", output

        ${second.toh.meta.machine.name}.succeed("systemctl restart patroni-initialization.service")
        output = ${second.toh.meta.machine.name}.succeed("${runs}")
        assert output.strip() == "sql,systemd,nushell", output
      '';
    }
  );

  self.nixosTests.services-patroni-cli = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.programs.cli.enable = true;
        toh.capabilities.leasing.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.database.enable = true;
      };
    };

    toh.test.commands.perNodeInCluster.node = [
      ''command_node.wait_until_succeeds("systemctl is-active toh-database-online.target", timeout=WAIT_STACK)''
      ''command_node.succeed("toh database --user postgres --database __toh_initialization -c 'select * from initializations;'")''
    ];

    # NOTE: script gives the session of usql a terminal of its own, and the CLI
    # of the tests runs in script mode unless told otherwise. The line editor
    # of usql asks the terminal where its cursor is and waits for the answer,
    # which script never gives, so the session takes no input and never ends on
    # its own: the test checks that it logs in, then ends it
    toh.test.commands.suffix =
      let
        session = "TERM=dumb TOH_CLI_INTERACTION=terminal timeout 15 script -qec 'toh database --user postgres' /dev/null < /dev/null";
      in
      ''
        _, output = node1.execute(${builtins.toJSON session})
        assert "Connected with driver postgres" in output, output
      '';
  };
}
