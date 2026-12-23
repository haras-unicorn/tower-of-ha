{ selfLib, ... }:

{
  self.lib.programs.cli.parts.shell = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.shell = ./preview.toml;

  self.nixosModules.capabilities-shell = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.shell;

        servingMachines = builtins.filter (
          machine: machine.config.toh.capabilities.shell.enable
        ) config.toh.meta.cluster.machineList;

        logins = builtins.listToAttrs (
          builtins.map (machine: {
            inherit (machine) name;
            value = {
              address = machine.meta.network.ip;
              user = machine.config.toh.meta.user.user;
            };
          }) servingMachines
        );
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "shell") {
          toh.programs.cli.parts.shell = lib.mkMerge [
            selfLib.programs.cli.parts.shell
            {
              runtimeInputs = [ pkgs.openssh ];
              textVariables = {
                TOH_CLI_SHELL = builtins.toJSON {
                  inherit (cfg) port;
                  machines = logins;
                };
              };
            }
          ];
        };

        options.toh.capabilities.shell = {
          enable = lib.mkEnableOption "serving the shell capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "shell");
            default = null;
            description = ''
              The implementation of the shell capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };

          client = lib.mkEnableOption ''
            logging in from this machine, as the user of the cluster, to the
            machines that serve the shell; a machine that serves it may log in
            to the others anyway
          '';

          port = lib.mkOption {
            type = lib.types.port;
            description = "The port the machines that serve the shell listen on";
          };

          servers = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            readOnly = true;
            default = builtins.map (machine: machine.meta.network.ip) servingMachines;
            defaultText = lib.literalExpression "addresses of the machines that serve the shell";
            description = "Addresses of the machines that serve the shell";
          };
        };
      };
  };
}
