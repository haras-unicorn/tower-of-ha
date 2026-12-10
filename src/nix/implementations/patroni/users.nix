{ selfLib, ... }:

{
  self.nixosModules.services-patroni-users = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        runsPatroni = config.toh.services.patroni.enable;

        connectTimeout = builtins.toString config.toh.services.patroni.connectTimeout;

        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.postgresql.endpoint;

        superusers = builtins.attrValues selfLib.services.patroni.superusers;

        sans = [
          proxyAttrs.host
          config.toh.meta.network.ip
          "localhost"
          "127.0.0.1"
        ];

        inherit
          (selfLib.users.ofService config {
            service = "patroni";
            extend =
              { name, value }:
              let
                isSuperuser = builtins.elem name superusers;
              in
              {
                inherit isSuperuser;

                isCliUser = !isSuperuser || name == selfLib.services.patroni.superusers.superuser;

                owner = if isSuperuser then config.services.patroni.user else value.user;
                group = if isSuperuser then config.services.patroni.group else value.group;
              };
          })
          usersList
          mergeByUser
          ;
      in
      {
        options.toh.services.patroni.users = lib.mkOption {
          default = { };
          type = lib.types.attrsOf (
            lib.types.submodule [
              (selfLib.users.module {
                service = "patroni";
                osUsers = config.users.users;
                certs = selfLib.services.patroni.certs;
                rootUsers = superusers;
                files = {
                  password = {
                    file = selfLib.services.patroni.password;
                    description = "Path to user Patroni password file";
                  };
                  env = {
                    file = selfLib.services.patroni.env;
                    description = "Path to user Patroni environment file";
                  };
                  url = {
                    file = selfLib.services.patroni.url;
                    description = "Path to user Patroni URL file";
                  };
                  ca = {
                    file = selfLib.services.patroni.certs.ca;
                    description = "Path to user Patroni root certificate";
                  };
                  crt = {
                    file = selfLib.services.patroni.certs.crt;
                    description = "Path to user Patroni certificate";
                  };
                  key = {
                    file = selfLib.services.patroni.certs.key;
                    description = "Path to user Patroni key";
                  };
                };
              })
              (
                { name, ... }:
                {
                  options = {
                    dbName = lib.mkOption {
                      type = lib.types.str;
                      default = name;
                      description = "Database name for this user";
                    };
                    dbUser = lib.mkOption {
                      type = lib.types.str;
                      default = name;
                      description = "Database user name";
                    };
                    dbLocale = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                      description = "Locale of the database, or null for the server default";
                    };
                  };
                }
              )
            ]
          );
        };

        config = {
          toh.capabilities.database.logins =
            lib.mkIf (selfLib.implementing.provides config "database" "patroni")
              (
                builtins.listToAttrs (
                  builtins.map (
                    {
                      user,
                      dbName,
                      isSuperuser,
                      ...
                    }:
                    {
                      name = user;
                      value = {
                        database = if isSuperuser then "postgres" else dbName;
                        password = "patroni-${user}-pass";
                        certificate = "patroni-${user}-public";
                        key = "patroni-${user}-private";
                        authority = "openssl-ca-public";
                      };
                    }
                  ) (builtins.filter ({ generateSecrets, isCliUser, ... }: generateSecrets && isCliUser) usersList)
                )
              );

          toh.services.patroni.init.sql.files = mergeByUser (
            {
              user,
              generateSecrets,
              isSuperuser,
              ...
            }:
            lib.mkBefore [
              (lib.mkIf (generateSecrets && !isSuperuser && runsPatroni) {
                ${user} = config.toh.meta.sops.secrets."patroni-${user}-init".path;
              })
            ]
          );

          toh.meta.sops.secrets = mergeByUser (
            {
              user,
              installSecrets,
              generateSecrets,
              env,
              url,
              ca,
              crt,
              key,
              password,
              isSuperuser,
              owner,
              group,
              ...
            }:
            lib.mkMerge [
              (lib.mkIf installSecrets (
                selfLib.programs.pki.sopsSecrets {
                  name = "patroni-${user}";
                  ca = "patroni-${user}-ca";
                  attrs = { inherit owner group; };
                  paths = {
                    inherit ca;
                    public = crt;
                    private = key;
                  };
                }
              ))
              (lib.mkIf installSecrets {
                "patroni-${user}-env" = {
                  inherit owner group;
                  path = env;
                  mode = "0400";
                };
                "patroni-${user}-url" = {
                  inherit owner group;
                  path = url;
                  mode = "0400";
                };
                "patroni-${user}-pass" = {
                  inherit owner group;
                  path = password;
                  mode = "0400";
                };
              })
              (lib.mkIf (generateSecrets && !isSuperuser && runsPatroni) {
                "patroni-${user}-init" = {
                  owner = config.systemd.services.patroni.serviceConfig.User;
                  group = config.systemd.services.patroni.serviceConfig.Group;
                  mode = "0400";
                };
              })
            ]
          );

          toh.meta.cryl.machine = mergeByUser (
            {
              user,
              installSecrets,
              generateSecrets,
              isSuperuser,
              ca,
              crt,
              key,
              dbName,
              dbUser,
              dbLocale,
              ...
            }:
            let
              initsUser = generateSecrets && !isSuperuser && runsPatroni;
            in
            lib.mkIf (installSecrets || initsUser) [
              {
                "patroni-${user}" = {
                  generations =
                    lib.optionals installSecrets [
                      {
                        generator = "copy";
                        arguments = {
                          renew = true;
                          from = "cluster/patroni-${user}-pass";
                          to = "patroni-${user}-pass";
                        };
                      }
                      (selfLib.programs.pki.tlsLeaf {
                        name = "patroni-${user}";
                        commonName = user;
                        inherit sans;
                      })
                      {
                        generator = "mustache";
                        arguments = {
                          name = "patroni-${user}-env";
                          renew = true;
                          listing = {
                            type = "map";
                            value = {
                              PATRONI_USER_PASS = "cluster/patroni-${user}-pass";
                            };
                          };
                          template = ''
                            PGHOST="${proxyAttrs.host}"
                            PGPORT="${builtins.toString proxyAttrs.port}"
                            PGUSER="${dbUser}"
                            PGPASSWORD="{{{PATRONI_USER_PASS}}}"
                            PGSSLMODE="verify-full"
                            PGSSLROOTCERT="${ca}"
                            PGSSLCERT="${crt}"
                            PGSSLKEY="${key}"
                            PGCONNECT_TIMEOUT="${connectTimeout}"
                          ''
                          + (lib.optionalString (!isSuperuser) ''
                            PGDATABASE="${dbName}"
                          '');
                        };
                      }
                      {
                        generator = "mustache";
                        arguments = {
                          name = "patroni-${user}-url";
                          renew = true;
                          listing = {
                            type = "map";
                            value = {
                              PATRONI_USER_PASS = "cluster/patroni-${user}-pass";
                            };
                          };
                          template = selfLib.url.makeUrl {
                            protocol = "postgresql";
                            inherit (proxyAttrs) host port;
                            user = dbUser;
                            password = "{{{PATRONI_USER_PASS}}}";
                            path = if isSuperuser then null else dbName;
                            parameters = {
                              sslmode = "verify-full";
                              sslrootcert = ca;
                              sslcert = crt;
                              sslkey = key;
                              connect_timeout = connectTimeout;
                            };
                          };
                        };
                      }
                    ]
                    ++ lib.optional initsUser {
                      generator = "mustache";
                      arguments = {
                        name = "patroni-${user}-init";
                        renew = true;
                        listing = {
                          type = "map";
                          value = {
                            PATRONI_USER_PASS = "cluster/patroni-${user}-pass";
                          };
                        };
                        template = ''
                          select 'create user ${dbUser} with password '''{{PATRONI_USER_PASS}}''''
                          where not exists (select from pg_catalog.pg_roles where rolname = '${dbUser}')\gexec

                          select 'create database ${dbName}${
                            lib.optionalString (
                              dbLocale != null
                            ) " template template0 lc_collate ''${dbLocale}'' lc_ctype ''${dbLocale}''"
                          }'
                          where not exists (select from pg_database where datname = '${dbName}')\gexec

                          \c ${dbName}

                          alter default privileges in schema public grant all on tables to ${dbUser};
                          alter default privileges in schema public grant all on sequences to ${dbUser};
                          alter default privileges in schema public grant all on functions to ${dbUser};
                          alter default privileges in schema public grant all on types to ${dbUser};

                          grant usage on schema public to ${dbUser};
                          grant create on schema public to ${dbUser};

                          grant all on all tables in schema public to ${dbUser};
                          grant all on all sequences in schema public to ${dbUser};
                          grant all on all functions in schema public to ${dbUser};
                        '';
                      };
                    };
                };
              }
            ]
          );

          toh.meta.cryl.cluster = mergeByUser (
            { user, generateSecrets, ... }:
            lib.mkIf generateSecrets [
              {
                "patroni-${user}" = {
                  generations = [
                    {
                      generator = "key";
                      arguments = {
                        name = "patroni-${user}-pass";
                      };
                    }
                  ];
                };
              }
            ]
          );

          toh.services.patroni.createUserGroup = mergeByUser (
            { installSecrets, ... }: lib.mkIf installSecrets true
          );

          toh.programs.pki.generateCa = mergeByUser ({ generateSecrets, ... }: lib.mkIf generateSecrets true);
        };
      };
  };
}
