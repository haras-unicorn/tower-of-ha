{
  self.nixosModules.programs-backup = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.programs.backup;
      in
      {
        options.toh.programs.backup = {
          repository = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = "sftp:backup@example.com:/srv/toh";
            description = ''
              The restic repository the CLI backs up to, anything restic
              takes, or null to pass it to every command with `--repository`
              or in `TOH_CLI_BACKUP_REPOSITORY`. It belongs outside the
              cluster, so that the backups outlive it.
            '';
          };

          passwordKey = lib.mkOption {
            type = lib.types.str;
            default = "toh-backup-pass";
            description = ''
              The key in cryl of the password of the repository, a secret of
              the cluster.
            '';
          };
        };

        config = lib.mkMerge [
          {
            toh.programs.cli.parts.backup = {
              runtimeInputs = [ pkgs.restic ];
              textFile = ./cli.nu;
            };

            toh.programs.cli.environment.TOH_CLI_BACKUP = builtins.toJSON {
              inherit (cfg) repository;
              password = cfg.passwordKey;
            };

            toh.meta.cryl.cluster = [
              {
                toh-backup = {
                  generations = [
                    {
                      generator = "key";
                      arguments = {
                        name = cfg.passwordKey;
                      };
                    }
                  ];
                };
              }
            ];
          }
          # NOTE: on a machine, the CLI reads its secrets from sops, as the
          # user of the cluster
          (lib.mkIf config.toh.programs.cli.enable {
            toh.meta.sops.secrets.${cfg.passwordKey} = {
              owner = config.toh.meta.user.user;
              mode = "0400";
            };

            toh.meta.cryl.machine = [
              {
                toh-backup = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/${cfg.passwordKey}";
                        to = cfg.passwordKey;
                      };
                    }
                  ];
                };
              }
            ];
          })
        ];
      };
  };
}
