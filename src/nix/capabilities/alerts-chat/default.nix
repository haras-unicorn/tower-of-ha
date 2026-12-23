{ selfLib, ... }:

{
  self.lib.programs.cli.parts.alerts-chat = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.alerts-chat = ./preview.toml;

  self.nixosModules.capabilities-alerts-chat = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.alerts-chat;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "alerts-chat") {
          toh.programs.cli.parts.alerts-chat = lib.mkMerge [
            selfLib.programs.cli.parts.alerts-chat
            {
              runtimeInputs = [ pkgs.curl ];
              textVariables = {
                TOH_CLI_ALERTS_CHAT = builtins.toJSON {
                  inherit (cfg) url invite;
                  authority = selfLib.programs.pki.authority;
                };
              };
            }
          ];
        };

        options.toh.capabilities.alerts-chat = {
          enable = lib.mkEnableOption "serving the alerts-chat capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "alerts-chat");
            default = null;
            description = ''
              The implementation of the alerts-chat capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };

          url = lib.mkOption {
            type = lib.types.str;
            description = ''
              The URL that the alerts capability posts its alerts to, in the
              webhook format of Alertmanager
            '';
          };

          invite = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "@me:matrix.example.com" ];
            description = "Chat users invited into the room of the alerts, so that they get them";
          };
        };
      };
  };
}
