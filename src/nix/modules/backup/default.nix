# NOTE: this service is incomplete and requires to be tested thoroughly!!!
# please do not take into account anything in this service file or its test file

{ selfLib, ... }:

{
  self.nixosModules.programs-cli-backup = {
    flake = true;
    value =
      {
        pkgs,
        lib,
        config,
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
          toh.overlays.cli-physical-backup = selfLib.cli.makeOverlay {
            extraRuntimeInputs = pkgs: [ pkgs.openssh ];
            extraTextFile = ./backup.nu;
            extraTextVariables = {
              TOH_BACKUP_TYPE = "physical";
              TOH_BACKUP_COMMANDS = builtins.concatStringsSep "\n\n" (
                backupCfg.physical.files ++ backupCfg.physical.scripts
              );
            };
          };

          toh.overlays.cli-logical-backup = selfLib.cli.makeOverlay {
            extraRuntimeInputs = pkgs: [ pkgs.openssh ];
            extraTextFile = ./backup.nu;
            extraTextVariables = {
              TOH_BACKUP_TYPE = "logical";
              TOH_BACKUP_COMMANDS = builtins.concatStringsSep "\n\n" (
                backupCfg.logical.files ++ backupCfg.logical.scripts
              );
            };
          };

          toh.overlays.cli-physical-restore = selfLib.cli.makeOverlay {
            extraRuntimeInputs = pkgs: [ pkgs.openssh ];
            extraTextFile = ./restore.nu;
            extraTextVariables = {
              TOH_RESTORE_TYPE = "physical";
              TOH_RESTORE_COMMANDS = builtins.concatStringsSep "\n\n" (
                restoreCfg.physical.files ++ restoreCfg.physical.scripts
              );
            };
          };

          toh.overlays.cli-logical-restore = selfLib.cli.makeOverlay {
            extraRuntimeInputs = pkgs: [ pkgs.openssh ];
            extraTextFile = ./restore.nu;
            extraTextVariables = {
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
