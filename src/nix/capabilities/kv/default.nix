{ selfLib, ... }:

{
  self.lib.programs.cli.parts.kv = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.kv = ./preview.toml;

  self.lib.capabilities.kv = {
    protocols = [
      "redis"
      "rediss"
    ];
    permissions = {
      all = "all";
      none = "none";
      health = "health";
      keyspace = "keyspace";
      read = "read";
      write = "write";
      set = "set";
      sortedset = "sortedset";
      list = "list";
      hash = "hash";
      string = "string";
      bitmap = "bitmap";
      hyperloglog = "hyperloglog";
      geo = "geo";
      stream = "stream";
      pubsub = "pubsub";
      admin = "admin";
      fast = "fast";
      slow = "slow";
      blocking = "blocking";
      dangerous = "dangerous";
      connection = "connection";
      transaction = "transaction";
      scripting = "scripting";
    };
  };

  self.nixosModules.capabilities-kv = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.kv;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "kv") {
          toh.programs.cli.parts.kv = lib.mkMerge [
            selfLib.programs.cli.parts.kv
            {
              runtimeInputs = [ pkgs.valkey ];
              textVariables = {
                TOH_CLI_KV = builtins.toJSON {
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
        };

        options.toh.capabilities = {
          kv = {
            enable = lib.mkEnableOption "serving the kv capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "kv");
              default = null;
              description = ''
                The implementation of the kv capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            protocol = lib.mkOption {
              type = lib.types.enum selfLib.capabilities.kv.protocols;
              description = "KV store protocol";
            };

            host = lib.mkOption {
              type = lib.types.str;
              description = "KV store host";
            };

            port = lib.mkOption {
              type = lib.types.port;
              description = "KV store port";
            };

            databases = {
              register = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = { };
                example = {
                  "3000" = "forgejo-session";
                };
                description = ''
                  The databases that the apps of this machine take, from the
                  number of the database to the name of the app. The same
                  number for two names makes the machine fail to evaluate, and
                  so does the same number for two names on two machines of the
                  cluster, because the databases are shared by all of them.
                '';
              };

              at = lib.mkOption {
                type = lib.types.attrsOf lib.types.ints.unsigned;
                default = { };
                example = {
                  forgejo-session = 3000;
                };
                description = ''
                  The databases of the apps of every machine of the cluster the
                  other way round, from the name of the app to the number of its
                  database, made from the `register` of every machine by the
                  implementation. A name with two numbers makes the machine fail
                  to evaluate.
                '';
              };
            };

            apps = lib.mkOption {
              default = { };
              description = "App registration for ToH KV store";
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, config, ... }:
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

                      prefix = lib.mkOption {
                        type = lib.types.oneOf [
                          lib.types.str
                          (lib.types.enum [
                            "all"
                            "none"
                          ])
                        ];
                        default = "all";
                        description = "Key prefix for the ACL user";
                      };

                      channels = lib.mkOption {
                        type = lib.types.oneOf [
                          lib.types.str
                          (lib.types.enum [
                            "all"
                            "none"
                          ])
                        ];
                        default = config.prefix;
                        defaultText = lib.literalExpression "prefix";
                        description = ''
                          Channel prefix for the ACL user; channels have no
                          database, so an app without a key prefix may still
                          need one
                        '';
                      };

                      database = lib.mkOption {
                        type = lib.types.oneOf [
                          lib.types.str
                          (lib.types.enum [
                            "all"
                            "none"
                          ])
                        ];
                        example = "forgejo-session";
                        description = ''
                          Database for the ACL user, by the name it has in
                          `databases`, or all or none of them
                        '';
                      };

                      permissions = lib.mkOption {
                        type = lib.types.listOf (lib.types.enum (builtins.attrValues selfLib.capabilities.kv.permissions));
                        default = [
                          selfLib.capabilities.kv.permissions.read
                          selfLib.capabilities.kv.permissions.write
                          selfLib.capabilities.kv.permissions.keyspace
                          selfLib.capabilities.kv.permissions.connection
                        ];
                        description = "Permissions for ACL user";
                      };
                    };
                  }
                )
              );
            };

            instances = lib.mkOption {
              default = { };
              description = "Instance registration for ToH KV store";
              type = lib.types.attrsOf (
                lib.types.submodule ({
                  options = {
                    user = lib.mkOption {
                      type = lib.types.str;
                      description = "KV store user name";
                    };

                    password = lib.mkOption {
                      type = lib.types.str;
                      description = "KV store user password file path";
                    };

                    url = lib.mkOption {
                      type = lib.types.str;
                      description = "KV store URL file path";
                    };

                    prefix = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                      description = "KV store key prefix to use";
                    };

                    database = lib.mkOption {
                      type = lib.types.nullOr lib.types.ints.unsigned;
                      default = null;
                      description = "KV store database index to use";
                    };

                    ssl.ca = lib.mkOption {
                      type = lib.types.path;
                      description = "KV store CA path";
                    };

                    ssl.crt = lib.mkOption {
                      type = lib.types.path;
                      description = "KV store certificate path";
                    };

                    ssl.key = lib.mkOption {
                      type = lib.types.path;
                      description = "KV store certificate key path";
                    };

                    parameters = lib.mkOption {
                      type = lib.types.attrsOf lib.types.str;
                      default = { };
                      description = "KV store URL parameters";
                    };
                  };
                })
              );
            };

            logins = lib.mkOption {
              default = { };
              description = ''
                How the CLI logs in to the kv store as each user, by the keys
                in cryl of the secrets of the user, which the implementation
                sets.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    password = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                      example = "kv-alice-pass";
                      description = "The key of the password, or null for none";
                    };

                    certificate = lib.mkOption {
                      type = lib.types.str;
                      example = "kv-alice-public";
                      description = "The key of the certificate of the user";
                    };

                    key = lib.mkOption {
                      type = lib.types.str;
                      example = "kv-alice-private";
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
