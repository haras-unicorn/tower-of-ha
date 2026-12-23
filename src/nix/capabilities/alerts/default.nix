{ selfLib, ... }:

{
  self.lib.programs.cli.parts.alerts = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.alerts = ./preview.toml;

  self.nixosModules.capabilities-alerts = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      {
        config = lib.mkIf (selfLib.implementing.provided config "alerts") {
          toh.programs.cli.parts.alerts = lib.mkMerge [
            selfLib.programs.cli.parts.alerts
            {
              runtimeInputs = [ pkgs.prometheus-alertmanager ];
              textVariables = {
                TOH_CLI_ALERTS = builtins.toJSON {
                  inherit (config.toh.capabilities.alerts) url;
                  authority = selfLib.programs.pki.authority;
                };
              };
            }
          ];
        };

        options.toh.capabilities = {
          alerts = {
            enable = lib.mkEnableOption "serving the alerts capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "alerts");
              default = null;
              description = ''
                The implementation of the alerts capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            host = lib.mkOption {
              type = lib.types.str;
              description = "Alerts API host (via proxy)";
            };

            port = lib.mkOption {
              type = lib.types.port;
              default = 443;
              description = "Alerts API port (via proxy)";
            };

            url = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "https://${config.toh.capabilities.alerts.host}:${builtins.toString config.toh.capabilities.alerts.port}";
              defaultText = lib.literalExpression ''"https://''${config.toh.capabilities.alerts.host}:''${builtins.toString config.toh.capabilities.alerts.port}"'';
              description = ''
                Base URL of the alerts API, which speaks the API of Alertmanager
                (derived from host and port)
              '';
            };

            managers = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = ''
                Addresses (`host:port`) of every alert manager. Every collector
                sends its alerts to all of them, not through the proxy, so that
                the managers can send each alert once.
              '';
            };
          };
        };
      };
  };
}
