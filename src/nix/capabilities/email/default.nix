{ selfLib, ... }:

{
  self.lib.programs.cli.parts.email = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.email = ./preview.toml;

  self.lib.capabilities.email = {
    makeAddress =
      {
        name,
        host,
        port ? null,
      }:
      if port == null then "${name}@${host}" else "${name}@${host}:${builtins.toString port}";
  };

  self.nixosModules.capabilities-email = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.email;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "email") {
          toh.programs.cli.parts.email = lib.mkMerge [
            selfLib.programs.cli.parts.email
            {
              runtimeInputs = [
                pkgs.himalaya
                pkgs.coreutils
              ];
              textVariables = {
                TOH_CLI_EMAIL = builtins.toJSON {
                  inherit (cfg)
                    submission
                    imap
                    logins
                    ;
                };
              };
            }
          ];
        };

        options.toh.capabilities = {
          email = {
            enable = lib.mkEnableOption "serving the email capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "email");
              default = null;
              description = ''
                The implementation of the email capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            domain = lib.mkOption {
              type = lib.types.str;
              default = "email.${config.toh.meta.domains.topLevel}";
              description = "Email domain.";
            };

            admin = lib.mkOption {
              type = lib.types.str;
              description = "Admin email address.";
            };

            submission = {
              host = lib.mkOption {
                type = lib.types.str;
                description = "Host that takes mail submission over implicit TLS.";
              };

              port = lib.mkOption {
                type = lib.types.port;
                description = "Port of mail submission over implicit TLS.";
              };
            };

            imap = {
              host = lib.mkOption {
                type = lib.types.str;
                description = "Host that serves IMAP over implicit TLS.";
              };

              port = lib.mkOption {
                type = lib.types.port;
                description = "Port of IMAP over implicit TLS.";
              };
            };

            apps = lib.mkOption {
              default = { };
              description = "Static email inbox registrations for services";
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, ... }:
                  {
                    options = {
                      user = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Email user owner linux user";
                      };

                      group = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Email user owner linux group";
                      };
                    };
                  }
                )
              );
            };

            emails = lib.mkOption {
              default = { };
              description = "Email inboxes for services";
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    address = lib.mkOption {
                      type = lib.types.str;
                      description = "Email address";
                    };

                    password = lib.mkOption {
                      type = lib.types.path;
                      description = "Path to email user password";
                    };
                  };
                }
              );
            };

            logins = lib.mkOption {
              default = { };
              description = ''
                How the CLI logs in to the email of each user, by the keys in
                cryl of the secrets of the user, which the implementation sets.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    address = lib.mkOption {
                      type = lib.types.str;
                      example = "alice@email.example.com";
                      description = "The address the user logs in and sends as";
                    };

                    password = lib.mkOption {
                      type = lib.types.str;
                      example = "email-alice-pass";
                      description = "The key of the password";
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
