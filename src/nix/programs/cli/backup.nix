# NOTE: this service is incomplete and requires to be tested thoroughly!!!
# please do not take into account anything in this service file or its test file

{
  self.nixosModules.programs-cli-backup = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.programs.cli;

        commands = kind: builtins.concatStringsSep "\n\n" (kind.files ++ kind.scripts);

        commandsOf = kinds: builtins.toJSON (builtins.mapAttrs (_: commands) kinds);
      in
      {
        options.toh.programs = {
          cli = {
            enableBackup = lib.mkEnableOption "ToH Backup CLI";
          };
        };

        config = lib.mkIf cfg.enableBackup {
          toh.programs.cli.parts.backup = {
            runtimeInputs = [ pkgs.openssh ];
            textFile = ./backup.nu;
            textVariables = {
              TOH_CLI_BACKUP_COMMANDS = commandsOf {
                inherit (config.toh.backup) physical logical;
              };
              TOH_CLI_RESTORE_COMMANDS = commandsOf {
                inherit (config.toh.restore) physical logical;
              };
            };
          };
        };
      };
  };
}
