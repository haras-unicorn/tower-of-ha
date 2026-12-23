{ selfLib, ... }:

{
  self.lib.programs.cli.parts.actions = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.actions = ./preview.toml;

  self.nixosModules.capabilities-actions = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      {
        # NOTE: runners take their jobs from the git service and tell it how
        # they went, so the commands of actions ask the git service, as one
        # of its users
        config =
          lib.mkIf
            (selfLib.implementing.provided config "actions" && selfLib.implementing.provided config "git")
            {
              toh.programs.cli.parts.actions = lib.mkMerge [
                selfLib.programs.cli.parts.actions
                {
                  runtimeInputs = [ pkgs.curl ];
                  textVariables = {
                    TOH_CLI_ACTIONS = builtins.toJSON (selfLib.capabilities.git.cli config);
                  };
                }
              ];
            };

        options.toh.capabilities.actions = {
          enable = lib.mkEnableOption "serving the actions capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "actions");
            default = null;
            description = ''
              The implementation of the actions capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };
        };
      };
  };
}
