{ selfLib, ... }:

{
  self.lib.programs.cli.parts.git = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.git = ./preview.toml;

  /**
    The data the commands of the git capability in the CLI get, which the
    commands of the actions capability share, since runners serve the git
    service: the base URL of the service, with its port when that is not the
    default one, the key of the CA it is checked with, and the logins.
  */
  self.lib.capabilities.git.cli =
    config:
    let
      cfg = config.toh.capabilities.git;
    in
    {
      url = if cfg.http.port == 443 then cfg.url else "${cfg.url}:${builtins.toString cfg.http.port}";
      authority = selfLib.programs.pki.authority;
      inherit (cfg) logins;
    };

  self.nixosModules.capabilities-git = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.git;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "git") {
          toh.programs.cli.parts.git = lib.mkMerge [
            selfLib.programs.cli.parts.git
            {
              runtimeInputs = [ pkgs.git ];
              textVariables = {
                TOH_CLI_GIT = builtins.toJSON (selfLib.capabilities.git.cli config);
              };
            }
          ];
        };

        options.toh.capabilities = {
          git = {
            enable = lib.mkEnableOption "serving the git capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "git");
              default = null;
              description = ''
                The implementation of the git capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            http = {
              host = lib.mkOption {
                type = lib.types.str;
                description = "Git HTTP host (via proxy)";
              };

              port = lib.mkOption {
                type = lib.types.port;
                default = 443;
                description = "Git HTTP port (via proxy)";
              };
            };

            ssh = {
              host = lib.mkOption {
                type = lib.types.str;
                description = "Git SSH host (via proxy)";
              };

              port = lib.mkOption {
                type = lib.types.port;
                description = "Git SSH port (via proxy)";
              };

              user = lib.mkOption {
                type = lib.types.str;
                description = "Git SSH user";
              };
            };

            apps = lib.mkOption {
              default = { };
              description = "App registration for ToH git service";
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, ... }:
                  {
                    options = {
                      user = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Application git secrets owner linux user";
                      };

                      group = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Application git secrets owner linux group";
                      };
                    };
                  }
                )
              );
            };

            users = lib.mkOption {
              description = "Git users of the apps on this machine";
              default = { };
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    name = lib.mkOption {
                      type = lib.types.str;
                      description = "Git user name";
                    };

                    password = lib.mkOption {
                      type = lib.types.path;
                      description = "Path to the git user password";
                    };
                  };
                }
              );
            };

            url = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "https://${cfg.http.host}";
              defaultText = lib.literalExpression ''"https://''${config.toh.capabilities.git.http.host}"'';
              description = "Git service base URL (derived from HTTP host)";
            };

            logins = lib.mkOption {
              default = { };
              description = ''
                How the CLI logs in to the git service as each user, by the
                keys in cryl of the secrets of the user, which the
                implementation sets.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options.password = lib.mkOption {
                    type = lib.types.str;
                    example = "git-alice-pass";
                    description = "The key of the password of the user";
                  };
                }
              );
            };
          };
        };
      };
  };
}
