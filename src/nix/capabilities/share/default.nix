{ selfLib, ... }:

{
  self.lib.programs.cli.parts.share = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.share = ./preview.toml;

  self.nixosModules.capabilities-share = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.share;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "share") {
          toh.programs.cli.parts.share = lib.mkMerge [
            selfLib.programs.cli.parts.share
            {
              runtimeInputs = [ pkgs.samba ];
              textVariables = {
                TOH_CLI_SHARE = builtins.toJSON {
                  inherit (cfg) host port logins;
                };
              };
            }
          ];
        };

        options.toh.capabilities = {
          share = {
            enable = lib.mkEnableOption "serving the share capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "share");
              default = null;
              description = ''
                The implementation of the share capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            host = lib.mkOption {
              type = lib.types.str;
              description = "File share host (via proxy)";
            };

            port = lib.mkOption {
              type = lib.types.port;
              description = "File share port (via proxy)";
            };

            apps = lib.mkOption {
              default = { };
              description = ''
                App registration for ToH file shares. Every app gets a share and
                a user of its own, both named after the app.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, ... }:
                  {
                    options = {
                      user = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Application share secrets owner linux user";
                      };

                      group = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Application share secrets owner linux group";
                      };
                    };
                  }
                )
              );
            };

            shares = lib.mkOption {
              description = "File shares of the apps on this machine";
              default = { };
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    name = lib.mkOption {
                      type = lib.types.str;
                      description = "Share name";
                    };

                    user = lib.mkOption {
                      type = lib.types.str;
                      description = "Share user name";
                    };

                    password = lib.mkOption {
                      type = lib.types.path;
                      description = "Path to the share user password";
                    };
                  };
                }
              );
            };

            logins = lib.mkOption {
              default = { };
              description = ''
                How the CLI logs in to the share of each user, by the keys in
                cryl of the secrets of the user, which the implementation sets.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    share = lib.mkOption {
                      type = lib.types.str;
                      example = "alice";
                      description = "The name of the share of the user";
                    };

                    password = lib.mkOption {
                      type = lib.types.str;
                      example = "share-alice-pass";
                      description = "The key of the password of the user";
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
