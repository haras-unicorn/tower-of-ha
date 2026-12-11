{ lib, selfLib, ... }:

let
  app = "contract";

  clientModule = client: {
    imports = [ client ];

    users.groups.${app} = { };
    users.users.${app} = {
      isSystemUser = true;
      group = app;
    };
  };
in
{
  self.lib.test.contract = {
    inherit app clientModule;

    /**
      The Python that makes the faults of the test once on every server of
      the contract, see fault_each in src/nix/test/faults/faults.py. write
      and holds are Python lambdas from a value to a command of the client,
      and reader names the machine that runs holds instead of the client.
    */
    failover =
      {
        cfg,
        machines,
        write,
        holds,
        reader ? "None",
      }:
      let
        servers = builtins.filter (lib.hasPrefix "server") (builtins.attrNames machines);
      in
      ''
        fault_each(
          client,
          [${builtins.concatStringsSep ", " servers}],
          "${cfg.online}",
          """${cfg.redundant}""",
          ${write},
          ${holds},
          reader=${reader},
        )
      '';

    /**
      The Python that runs a command of the CLI of a capability on a server,
      as the first user of the CLI whose secret sops installed there, since
      the CLI of a test reads only the secrets of its own machine. command is
      the command after `toh`, like `ldap search`, secret is the field of a
      login that names that secret, and the server needs cliServer.
    */
    cli =
      {
        machines,
        capability,
        arguments,
        command ? capability,
        secret ? "password",
        server ? "server1",
      }:
      let
        machine = machines.${server};
        installed = builtins.map (sopsSecret: sopsSecret.key) (
          builtins.attrValues machine.toh.meta.sops.secrets
        );
        logins = machine.toh.capabilities.${capability}.logins;
        hasSecret = name: builtins.elem logins.${name}.${secret} installed;
        user = builtins.head (builtins.filter hasSecret (builtins.attrNames logins));
      in
      ''
        ${server}.wait_until_succeeds(
          "toh ${command} --user ${user} ${arguments}",
          timeout=WAIT_UP,
        )
      '';

    /**
      The module of a contract that gives its servers the CLI, for cli.
    */
    cliServer = capability: {
      toh.test.contracts.${capability}.server.toh.programs.cli.enable = true;
    };

    options = capability: {
      enable = lib.mkEnableOption "the ${capability} contract test";

      implementation = lib.mkOption {
        type = selfLib.implementing.type capability;
        description = "The ${capability} implementation under test";
      };

      server = lib.mkOption {
        type = lib.types.deferredModule;
        default = { };
        internal = true;
        description = ''
          Module of every server. The picked implementation sets it to its
          service and whatever that service depends on.
        '';
      };

      servers = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3;
        description = "Number of servers";
      };

      online = lib.mkOption {
        type = lib.types.str;
        default = "toh-${capability}-online.target";
        description = ''
          Unit that is active on a server once the ${capability} runs there,
          which the failover waits for after it revives a server
        '';
      };

      redundant = lib.mkOption {
        type = lib.types.str;
        default = "true";
        description = ''
          Command that succeeds on a server once the ${capability} can lose
          any one server, like a database with a synchronous replica; the
          failover waits for it before it kills the next server
        '';
      };
    };

    base =
      {
        kind,
        cfg,
        names,
        client,
        dnsHelper ? true,
      }:
      lib.mkMerge [
        {
          toh.test.clusters.server = {
            amount = cfg.servers;
            module = cfg.server;
          };

          toh.test.dns.enable = dnsHelper;
          toh.test.dns.zones = builtins.mapAttrs (name: addresses: {
            ${name} = addresses;
          }) names;
        }
        (selfLib.test.ofKind kind {
          client = clientModule client;
        })
      ];

    implementation =
      {
        capability,
        implementation,
        server,
        test ? { },
      }:
      { config, machines, ... }:
      let
        cfg = config.toh.test.contracts.${capability};
        picked = cfg.enable && cfg.implementation ? ${implementation};
        testConfig = if builtins.isFunction test then test { inherit config machines; } else test;
      in
      {
        config = lib.mkMerge [
          {
            toh.test.contracts.${capability}.server = lib.mkIf picked server;
          }
          (lib.mkIf picked testConfig)
        ];
      };
  };
}
