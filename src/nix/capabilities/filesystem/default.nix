{ selfLib, ... }:

{
  self.lib.programs.cli.parts.filesystem = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.filesystem = ./preview.toml;

  self.lib.capabilities.filesystem = {
    types = [
      "cephfs"
    ];
  };

  self.nixosModules.capabilities-filesystem = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.filesystem;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "filesystem" && cfg.backup != null) {
          toh.programs.cli.parts.filesystem = lib.mkMerge [
            selfLib.programs.cli.parts.filesystem
            {
              # NOTE: ceph-client has no ceph-fuse
              runtimeInputs = [ pkgs.ceph ];
              textVariables = {
                TOH_CLI_FILESYSTEM = builtins.toJSON {
                  inherit (cfg) type backup;
                };
              };
            }
          ];

          toh.programs.backup.capabilities.filesystem.order = 200;
        };

        options.toh.capabilities = {
          filesystem = {
            enable = lib.mkEnableOption "serving the filesystem capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "filesystem");
              default = null;
              description = ''
                The implementation of the filesystem capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            type = lib.mkOption {
              type = lib.types.enum selfLib.capabilities.filesystem.types;
              description = "Filesystem type";
            };

            backup = lib.mkOption {
              default = null;
              description = ''
                How the CLI mounts the whole filesystem to back it up and to
                restore it, which the implementation sets, or null for a
                filesystem without backups.
              '';
              type = lib.types.nullOr (
                lib.types.submodule {
                  options = {
                    name = lib.mkOption {
                      type = lib.types.str;
                      example = "filesystem";
                      description = "The name of the filesystem.";
                    };

                    monitors = lib.mkOption {
                      type = lib.types.str;
                      example = "[v2:10.0.0.1:3300,v1:10.0.0.1:6789]";
                      description = "Where the client finds the cluster, as `mon host` takes it.";
                    };

                    user = lib.mkOption {
                      type = lib.types.str;
                      example = "admin";
                      description = "The client the CLI mounts as, which may take snapshots.";
                    };

                    key = lib.mkOption {
                      type = lib.types.str;
                      example = "filesystem-admin-key";
                      description = "The key in cryl of the secret of the client.";
                    };
                  };
                }
              );
            };

            mounts = lib.mkOption {
              description = "Filesystem mounts by mount paths";
              default = { };
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, config, ... }:
                  {
                    options = {
                      directory = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        defaultText = lib.literalExpression "name";
                        description = "Mount from a subdirectory of the filesystem";
                      };
                      erase = lib.mkOption {
                        type = lib.types.bool;
                        default = false;
                        description = "Erase existing directory before mounting";
                      };
                      user = lib.mkOption {
                        type = lib.types.str;
                        default = "root";
                        description = "User owner of this mount";
                      };
                      group = lib.mkOption {
                        type = lib.types.str;
                        default = config.user;
                        description = "Group owner of this mount";
                      };
                      mode = lib.mkOption {
                        type = lib.types.str;
                        default = "0750";
                        description = "Mount permission mode";
                      };
                      share = lib.mkOption {
                        description = "SMB share options for mount";
                        default = null;
                        type = lib.types.nullOr (
                          lib.types.submodule {
                            options = {
                              name = lib.mkOption {
                                type = lib.types.str;
                                default = builtins.replaceStrings [ "/" ] [ "-" ] (lib.removePrefix "/" name);
                                defaultText = lib.literalExpression ''builtins.replaceStrings [ "/" ] [ "-" ] (lib.removePrefix "/" name)'';
                                description = "Share name";
                              };
                              fileMask = lib.mkOption {
                                type = lib.types.str;
                                default = "0644";
                                description = "File creation mask";
                              };
                              directoryMask = lib.mkOption {
                                type = lib.types.str;
                                default = "0755";
                                description = "Directory creation mask";
                              };
                            };
                          }
                        );
                      };
                    };
                  }
                )
              );
            };
          };
        };
      };
  };
}
