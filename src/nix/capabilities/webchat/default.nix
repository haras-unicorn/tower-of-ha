{ selfLib, ... }:

{
  self.lib.programs.cli.parts.webchat = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.webchat = ./preview.toml;

  self.nixosModules.capabilities-webchat = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.webchat;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "webchat") {
          toh.programs.cli.parts.webchat = lib.mkMerge [
            selfLib.programs.cli.parts.webchat
            {
              runtimeInputs = [ pkgs.curl ];
              textVariables = {
                TOH_CLI_WEBCHAT = builtins.toJSON {
                  inherit (cfg) url;
                  authority = selfLib.programs.pki.authority;
                };
              };
            }
          ];
        };

        options.toh.capabilities.webchat = {
          enable = lib.mkEnableOption "serving the webchat capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "webchat");
            default = null;
            description = ''
              The implementation of the webchat capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };

          host = lib.mkOption {
            type = lib.types.str;
            description = "The host people open the web client of the chat on";
          };

          port = lib.mkOption {
            type = lib.types.port;
            default = 443;
            description = "The port people open the web client of the chat on";
          };

          url = lib.mkOption {
            type = lib.types.str;
            readOnly = true;
            default = "https://${cfg.host}:${builtins.toString cfg.port}";
            defaultText = lib.literalExpression ''"https://''${config.toh.capabilities.webchat.host}:''${builtins.toString config.toh.capabilities.webchat.port}"'';
            description = "The URL of the web client of the chat";
          };
        };
      };
  };
}
