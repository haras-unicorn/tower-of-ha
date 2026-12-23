{ selfLib, ... }:

{
  self.lib.programs.cli.parts.s3 = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.s3 = ./preview.toml;

  self.lib.capabilities.s3 = {
    protocols = [
      "s3"
    ];
  };

  self.nixosModules.capabilities-s3 = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.s3;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "s3") {
          toh.programs.cli.parts.s3 = lib.mkMerge [
            selfLib.programs.cli.parts.s3
            {
              runtimeInputs = [
                pkgs.s3cmd
                pkgs.rclone
              ];
              textVariables = {
                TOH_CLI_S3 = builtins.toJSON {
                  inherit (cfg)
                    host
                    port
                    region
                    logins
                    backup
                    ;
                };
              };
            }
          ];

          toh.programs.backup.capabilities.s3 = lib.mkIf (cfg.backup.user != null) {
            order = 300;
          };
        };

        options.toh.capabilities = {
          s3 = {
            enable = lib.mkEnableOption "serving the s3 capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "s3");
              default = null;
              description = ''
                The implementation of the s3 capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            protocol = lib.mkOption {
              type = lib.types.enum selfLib.capabilities.s3.protocols;
              description = "S3 protocol";
            };

            host = lib.mkOption {
              type = lib.types.str;
              description = "S3 host";
            };

            port = lib.mkOption {
              type = lib.types.port;
              description = "S3 port";
            };

            region = lib.mkOption {
              type = lib.types.str;
              description = "S3 region";
            };

            apps = lib.mkOption {
              default = { };
              description = "App registration for ToH S3 store";
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, ... }:
                  {
                    options = {
                      user = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Application secrets owner linux user";
                      };

                      group = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Application secrets owner linux group";
                      };
                    };
                  }
                )
              );
            };

            buckets = lib.mkOption {
              default = { };
              description = "Bucket registration for ToH S3 store";
              type = lib.types.attrsOf (
                lib.types.submodule ({
                  options = {
                    keyId = lib.mkOption {
                      type = lib.types.str;
                      description = "S3 key id file path";
                    };

                    secretKey = lib.mkOption {
                      type = lib.types.str;
                      description = "S3 secret key file path";
                    };
                  };
                })
              );
            };

            backup.user = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = ''
                The user of the logins that backs up and restores the buckets,
                which the implementation sets and lets read and write every
                bucket, or null for an S3 store without backups.
              '';
            };

            logins = lib.mkOption {
              default = { };
              description = ''
                How the CLI logs in to the S3 store as each user, by the keys in
                cryl of the secrets of the user, which the implementation sets.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    accessKey = lib.mkOption {
                      type = lib.types.str;
                      example = "s3-alice-id";
                      description = "The key of the id of the access key";
                    };

                    secretKey = lib.mkOption {
                      type = lib.types.str;
                      example = "s3-alice-secret";
                      description = "The key of the secret of the access key";
                    };
                  };
                }
              );
            };
          };
        };
      };
  };
}
