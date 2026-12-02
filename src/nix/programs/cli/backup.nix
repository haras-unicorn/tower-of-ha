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
        backupCfg = config.toh.backup;
        restoreCfg = config.toh.restore;
      in
      {
        options.toh.programs = {
          cli = {
            enableBackup = lib.mkEnableOption "ToH Backup CLI";
          };
        };

        config = lib.mkIf cfg.enableBackup {
          toh.programs.cli.parts.physical-backup = {
            runtimeInputs = [ pkgs.openssh ];
            textFile = ./backup.nu;
            textVariables = {
              TOH_BACKUP_TYPE = "physical";
              TOH_BACKUP_COMMANDS = builtins.concatStringsSep "\n\n" (
                backupCfg.physical.files ++ backupCfg.physical.scripts
              );
            };
          };

          toh.programs.cli.parts.logical-backup = {
            runtimeInputs = [ pkgs.openssh ];
            textFile = ./backup.nu;
            textVariables = {
              TOH_BACKUP_TYPE = "logical";
              TOH_BACKUP_COMMANDS = builtins.concatStringsSep "\n\n" (
                backupCfg.logical.files ++ backupCfg.logical.scripts
              );
            };
          };

          toh.programs.cli.parts.physical-restore = {
            runtimeInputs = [ pkgs.openssh ];
            textFile = ./restore.nu;
            textVariables = {
              TOH_RESTORE_TYPE = "physical";
              TOH_RESTORE_COMMANDS = builtins.concatStringsSep "\n\n" (
                restoreCfg.physical.files ++ restoreCfg.physical.scripts
              );
            };
          };

          toh.programs.cli.parts.logical-restore = {
            runtimeInputs = [ pkgs.openssh ];
            textFile = ./restore.nu;
            textVariables = {
              TOH_RESTORE_TYPE = "logical";
              TOH_RESTORE_COMMANDS = builtins.concatStringsSep "\n\n" (
                restoreCfg.logical.files ++ restoreCfg.logical.scripts
              );
            };
          };
        };
      };
  };
}
