{ selfLib, ... }:

{
  self.nixosModules.capabilities-git = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      {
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
              default = "https://${config.toh.capabilities.git.http.host}";
              defaultText = lib.literalExpression ''"https://''${config.toh.capabilities.git.http.host}"'';
              description = "Git service base URL (derived from HTTP host)";
            };
          };
        };
      };
  };
}
