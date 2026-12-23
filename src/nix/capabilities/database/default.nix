{ selfLib, ... }:

{
  self.lib.programs.cli.parts.database = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.database = ./preview.toml;

  self.lib.capabilities.database.protocols = [
    "postgresql"
    "mysql"
    "sqlite"
  ];

  self.nixosModules.capabilities-database = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.database;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "database") {
          toh.programs.cli.parts.database = lib.mkMerge [
            selfLib.programs.cli.parts.database
            {
              runtimeInputs = [ pkgs.usql ] ++ lib.optional (cfg.backup.tools != null) cfg.backup.tools;
              textVariables = {
                TOH_CLI_DATABASE = builtins.toJSON {
                  backup = {
                    inherit (cfg.backup) user skip;
                  };
                  inherit (cfg)
                    protocol
                    host
                    port
                    logins
                    ;
                };
              };
            }
          ];

          toh.programs.backup.capabilities.database = lib.mkIf (cfg.backup.user != null) {
            order = 100;
          };
        };

        options.toh.capabilities = {
          database = {
            enable = lib.mkEnableOption "serving the database capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "database");
              default = null;
              description = ''
                The implementation of the database capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            protocol = lib.mkOption {
              type = lib.types.enum selfLib.capabilities.database.protocols;
              description = "Database protocol";
            };

            host = lib.mkOption {
              type = lib.types.str;
              description = "Database host";
            };

            port = lib.mkOption {
              type = lib.types.port;
              description = "Database port";
            };

            apps = lib.mkOption {
              default = { };
              description = "App registration for ToH database";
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

                      dbName = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Database name";
                      };

                      dbUser = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Database user name";
                      };

                      dbLocale = lib.mkOption {
                        type = lib.types.nullOr lib.types.str;
                        default = null;
                        description = ''
                          Locale, for both collation and character type, that the
                          database is created with, or null for the default of the
                          server. Some apps refuse a database with another locale.
                        '';
                      };

                      init = {
                        sql = {
                          script = lib.mkOption {
                            type = lib.types.nullOr lib.types.str;
                            default = null;
                            description = "SQL string to execute during initialization of database";
                          };

                          file = lib.mkOption {
                            type = lib.types.nullOr lib.types.path;
                            default = null;
                            description = "SQL file path to execute during initialization of database";
                          };
                        };

                        nushell = {
                          script = lib.mkOption {
                            type = lib.types.nullOr lib.types.str;
                            default = null;
                            description = "Nushell string to execute during initialization of database";
                          };

                          file = lib.mkOption {
                            type = lib.types.nullOr lib.types.path;
                            default = null;
                            description = "Nushell file path to execute during initialization of database";
                          };
                        };

                        systemd = {
                          unit = lib.mkOption {
                            type = lib.types.nullOr lib.types.str;
                            default = null;
                            description = "Systemd unit to execute during initialization of database";
                          };
                        };
                      };
                    };
                  }
                )
              );
            };

            instances = lib.mkOption {
              default = { };
              description = "Instance registration for ToH database";
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    dbName = lib.mkOption {
                      type = lib.types.str;
                      description = "Database name";
                    };

                    dbUser = lib.mkOption {
                      type = lib.types.str;
                      description = "Database user name";
                    };

                    password = lib.mkOption {
                      type = lib.types.str;
                      description = "Database user password file path";
                    };

                    ssl.ca = lib.mkOption {
                      type = lib.types.path;
                      description = "Database SSL CA path";
                    };

                    ssl.crt = lib.mkOption {
                      type = lib.types.path;
                      description = "Database certificate path";
                    };

                    ssl.key = lib.mkOption {
                      type = lib.types.path;
                      description = "Database certificate key path";
                    };

                    parameters = lib.mkOption {
                      type = lib.types.attrsOf lib.types.str;
                      default = { };
                      description = "Database URL parameters";
                    };

                    url = lib.mkOption {
                      type = lib.types.str;
                      description = "Database URL file path";
                    };
                  };
                }
              );
            };

            backup = {
              user = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                example = "postgres";
                description = ''
                  The user of `logins` the CLI backs up and restores every
                  database as, which may read and write all of them, or null
                  when the implementation has no backups.
                '';
              };

              skip = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                example = [ "__toh_initialization" ];
                description = ''
                  The databases of the implementation itself, which a backup
                  leaves out, because the implementation makes them again.
                '';
              };

              tools = lib.mkOption {
                type = lib.types.nullOr lib.types.package;
                default = null;
                example = lib.literalExpression "pkgs.postgresql_18";
                description = ''
                  The clients that dump and restore a database of the
                  protocol, as new as the server, which refuses older ones.
                '';
              };
            };

            logins = lib.mkOption {
              default = { };
              description = ''
                How the CLI logs in to the database as each user, by the keys
                in cryl of the secrets of the user, which the implementation
                sets.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    database = lib.mkOption {
                      type = lib.types.str;
                      example = "alice";
                      description = "The database the user connects to by default";
                    };

                    password = lib.mkOption {
                      type = lib.types.str;
                      example = "database-alice-pass";
                      description = "The key of the password";
                    };

                    certificate = lib.mkOption {
                      type = lib.types.str;
                      example = "database-alice-public";
                      description = "The key of the certificate of the user";
                    };

                    key = lib.mkOption {
                      type = lib.types.str;
                      example = "database-alice-private";
                      description = "The key of the private key of the user";
                    };

                    authority = lib.mkOption {
                      type = lib.types.str;
                      example = "openssl-ca-public";
                      description = "The key of the certificate of the CA";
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
