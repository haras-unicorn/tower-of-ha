{ selfLib, ... }:

{
  self.nixosModules.services-forgejo-init = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.forgejo;

        settingsFormat = pkgs.formats.ini { };

        httpPort = cfg.httpPort;
        sshPort = cfg.sshPort;

        dbConfig = config.toh.capabilities.database;
        dbInstance = config.toh.capabilities.database.instances.forgejo;

        s3Config = config.toh.capabilities.s3;
        s3BucketConfig = config.toh.capabilities.s3.buckets.forgejo;

        kvSessionInstance = config.toh.capabilities.kv.instances.forgejo-session;
        kvCacheInstance = config.toh.capabilities.kv.instances.forgejo-cache;
        kvQueueInstance = config.toh.capabilities.kv.instances.forgejo-queue;

        emailConfig = config.toh.capabilities.email;
        emailInstance = config.toh.capabilities.email.emails.forgejo;

        oidcConfig = config.toh.capabilities.oidc;

        makeHttpProxyUrl = selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.forgejo.endpoint;
        proxyHttpAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.forgejo.endpoint;

        forgejoCfg = config.services.forgejo;
        configFile = cfg.config.path;
        forgejoSettings = settingsFormat.generate "forgejo-config" (
          builtins.removeAttrs forgejoCfg.settings [ "database" ]
        );
        forgejoDbType =
          if dbConfig.protocol == "postgresql" then
            "postgres"
          else if dbConfig.protocol == "mysql" then
            "mysql"
          else if dbConfig.protocol == "sqlite" then
            "sqlite3"
          else
            builtins.throw "Forgejo database type not supported";

        owner = "forgejo";
        group = "forgejo";

        serviceTargets = [
          "toh-database-online.target"
          "toh-s3-online.target"
          "toh-kv-online.target"
          "toh-filesystem-online.target"
          "toh-email-online.target"
          "toh-oidc-online.target"
        ];
        serviceDependencies = [
          "forgejo-config.service"
        ]
        ++ serviceTargets;
        serviceOrdering = selfLib.systemd.dependsOn serviceDependencies // {
          wantedBy = serviceTargets;
        };

        oidcClient = config.toh.capabilities.oidc.clients.forgejo;

        runnerMachines = builtins.filter (
          machine: machine.config.toh.capabilities.actions.enable
        ) config.toh.meta.cluster.machineList;

        forgejoInit = selfLib.nushell.makeApplication pkgs {
          name = "forgejo-init";
          runtimeInputs = [ forgejoCfg.package ];
          textFile = ./init.nu;
          textVariables = {
            TOH_FORGEJO_CONFIG = configFile;
            TOH_FORGEJO_OAUTH_BASE_URL = oidcConfig.baseUrl;
            TOH_FORGEJO_OAUTH_CLIENT_SECRET = oidcClient.clientSecret;
            TOH_FORGEJO_RETRIES = builtins.toJSON cfg.retries;
            TOH_FORGEJO_RUNNERS = builtins.toJSON (
              builtins.map (machine: {
                name = machine.name;
                secret = config.sops.secrets."forgejo-runner-machine-${machine.name}-secret".path;
              }) runnerMachines
            );
          };
        };
      in
      {
        options.toh.services = {
          forgejo = {
            config = {
              enable = lib.mkEnableOption "Enable forgejo config generation" // {
                default = cfg.enable || cfg.init.enable;
              };

              path = lib.mkOption {
                type = lib.types.path;
                default = "/run/secrets/forgejo-config";
                description = "Forgejo config location";
              };
            };

            init = {
              enable = lib.mkEnableOption "Forgejo initialization" // {
                default = cfg.enable;
              };
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.config.enable {
            services.forgejo = {
              database.createDatabase = false;
              lfs.enable = true;
              repositoryRoot = "/var/lib/forgejo/repositories";
              settings = {
                DEFAULT = {
                  RUN_MODE = "prod";
                  RUN_USER = forgejoCfg.user;
                  WORK_PATH = forgejoCfg.stateDir;
                };

                server = {
                  DOMAIN = proxyHttpAttrs.host;
                  ROOT_URL = makeHttpProxyUrl { };
                  HTTP_ADDR = config.toh.meta.network.ip;
                  HTTP_PORT = httpPort;
                  PROTOCOL = "http";
                  OFFLINE_MODE = true;
                  LFS_START_SERVER = true;
                  SSH_PORT = sshPort;
                  START_SSH_SERVER = true;
                  SSH_LISTEN_PORT = sshPort;
                  SSH_LISTEN_HOST = config.toh.meta.network.ip;
                  BUILTIN_SSH_SERVER_USER = owner;
                };

                # NOTE: anyone who logs in through Authelia gets an account, and
                # nobody can sign up otherwise; see the open question of the
                # design on static and dynamic people
                service = {
                  DISABLE_REGISTRATION = false;
                  ALLOW_ONLY_EXTERNAL_REGISTRATION = true;
                };

                oauth2_client = {
                  ENABLE_AUTO_REGISTRATION = true;
                  USERNAME = "preferred_username";
                };

                security = {
                  INSTALL_LOCK = true;
                };

                log = {
                  LEVEL = "Warn";
                };

                actions = {
                  ENABLED = true;
                };

                lfs = {
                  PATH = forgejoCfg.lfs.contentDir;
                };

                repository = {
                  ROOT = forgejoCfg.repositoryRoot;
                  DEFAULT_BRANCH = "main";
                  ENABLE_PUSH_CREATE_USER = true;
                };

                database = {
                  DB_TYPE = lib.mkForce (
                    if dbConfig.protocol == "postgresql" then
                      "postgres"
                    else if dbConfig.protocol == "mysql" then
                      "mysql"
                    else if dbConfig.protocol == "sqlite" then
                      "sqlite3"
                    else
                      builtins.throw "Forgejo database type not supported"
                  );
                  HOST = "${dbConfig.host}:${builtins.toString dbConfig.port}";
                  NAME = dbInstance.dbName;
                  USER = dbInstance.dbUser;
                  SSL_MODE = "verify-full";
                  AUTO_MIGRATION = false;
                };

                mailer = {
                  ENABLED = true;
                  PROTOCOL = "smtps";
                  SMTP_ADDR = emailConfig.domain;
                  SMTP_PORT = 25;
                  FROM = emailInstance.address;
                };

                openid = {
                  ENABLE_OPENID_SIGNIN = true;
                  WHITELISTED_URIS = oidcConfig.baseUrl;
                };

                storage = {
                  STORAGE_TYPE = "minio";
                  MINIO_ENDPOINT = "${s3Config.host}:${builtins.toString s3Config.port}";
                  MINIO_ACCESS_KEY_ID_FILE = s3BucketConfig.keyId;
                  MINIO_SECRET_ACCESS_KEY_FILE = s3BucketConfig.secretKey;
                  MINIO_BUCKET = "forgejo";
                  MINIO_LOCATION = s3Config.region;
                  MINIO_USE_SSL = true;
                };

                session = {
                  COOKIE_NAME = "forgejo-session";
                };
              };
            };

            # NOTE: the URL of a KV instance carries no database and always has
            # parameters, so Forgejo gets its database as one more of them
            systemd.services.forgejo-config = {
              script = ''
                cat "${forgejoSettings}" > "${configFile}"
                cat >> "${configFile}" <<EOF
                [session]
                PROVIDER = redis
                PROVIDER_CONFIG = "$(cat "${kvSessionInstance.url}")&db=${builtins.toString kvSessionInstance.database}"

                [cache]
                ADAPTER = redis
                HOST = "$(cat "${kvCacheInstance.url}")&db=${builtins.toString kvCacheInstance.database}"

                [queue]
                TYPE = redis
                CONN_STR = $(cat "${kvQueueInstance.url}")&db=${builtins.toString kvQueueInstance.database}

                [database]
                DB_TYPE = ${forgejoDbType}
                HOST = ${dbConfig.host}:${builtins.toString dbConfig.port}
                NAME = ${dbInstance.dbName}
                USER = ${dbInstance.dbUser}
                SSL_MODE = verify-full
                AUTO_MIGRATION = false
                PASSWD = "$(cat ${dbInstance.password})"

                [storage]
                STORAGE_TYPE = minio
                MINIO_ENDPOINT = ${s3Config.host}:${builtins.toString s3Config.port}
                MINIO_ACCESS_KEY_ID = "$(cat ${s3BucketConfig.keyId})"
                MINIO_SECRET_ACCESS_KEY = "$(cat ${s3BucketConfig.secretKey})"
                MINIO_BUCKET = forgejo
                MINIO_LOCATION = "${s3Config.region}"
                MINIO_USE_SSL = true
                EOF
                chmod 640 "${configFile}"
                chown "${owner}:${group}" "${configFile}"
              '';
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
            };

            systemd.services.forgejo = lib.mkIf cfg.enable serviceOrdering;

            systemd.services.forgejo-auth = lib.mkIf cfg.init.enable serviceOrdering;

            systemd.services.forgejo-actions = lib.mkIf cfg.init.enable serviceOrdering;

            systemd.targets.toh-git-online = selfLib.systemd.boundTo [ "forgejo-config.service" ];

            sops.secrets = {
              "forgejo-secret-key" = {
                inherit owner group;
                mode = selfLib.sops.modes.group;
              };
              "forgejo-internal-token" = {
                inherit owner group;
                mode = selfLib.sops.modes.group;
              };
              "forgejo-lfs-jwt-secret" = {
                inherit owner group;
                mode = selfLib.sops.modes.group;
              };
            };

            cryl.machineSteps.forgejo = [
              (selfLib.cryl.fromRun {
                "forgejo-secret-key" = "forgejo-secret-key";
                "forgejo-internal-token" = "forgejo-internal-token";
                "forgejo-jwt-secret" = "forgejo-jwt-secret";
                "forgejo-lfs-jwt-secret" = "forgejo-lfs-jwt-secret";
              })
            ];

            cryl.runSteps.forgejo = lib.mkBefore [
              {
                step = "key";
                name = "forgejo-secret-key";
                characters = 64;
              }
              {
                step = "key";
                name = "forgejo-internal-token";
                characters = 64;
              }
              {
                step = "key";
                name = "forgejo-jwt-secret";
                characters = 43;
              }
              {
                step = "key";
                name = "forgejo-lfs-jwt-secret";
                characters = 43;
              }
            ];

            toh.capabilities.filesystem.mounts."/var/lib/forgejo/repositories" = lib.mkIf cfg.enable {
              user = owner;
              group = group;
              mode = "0750";
            };

            systemd.services.forgejo-db-migrate = selfLib.systemd.dependsOn [ "forgejo-config.service" ] // {
              description = "Forgejo database migration";
              path = [ forgejoCfg.package ];
              script = ''forgejo migrate --config "${configFile}"'';
              serviceConfig = {
                User = owner;
                Group = group;
                Type = "oneshot";
              };
            };

            toh.capabilities.database.apps.forgejo = {
              user = owner;
              group = group;
              init.systemd.unit = "forgejo-db-migrate.service";
            };

            toh.capabilities.s3.apps.forgejo = {
              user = owner;
              group = group;
            };

            toh.capabilities.kv.databases.register = {
              ${builtins.toString httpPort} = "forgejo-session";
              ${builtins.toString (httpPort + 1)} = "forgejo-cache";
              ${builtins.toString (httpPort + 2)} = "forgejo-queue";
            };

            toh.capabilities.kv.apps.forgejo-session = {
              user = owner;
              group = group;
              database = "forgejo-session";
              prefix = "all";
              permissions = [
                selfLib.capabilities.kv.permissions.read
                selfLib.capabilities.kv.permissions.write
                selfLib.capabilities.kv.permissions.connection
                selfLib.capabilities.kv.permissions.keyspace
              ];
            };

            toh.capabilities.kv.apps.forgejo-cache = {
              user = owner;
              group = group;
              database = "forgejo-cache";
              prefix = "all";
              permissions = [
                selfLib.capabilities.kv.permissions.read
                selfLib.capabilities.kv.permissions.write
                selfLib.capabilities.kv.permissions.connection
                selfLib.capabilities.kv.permissions.keyspace
              ];
            };

            toh.capabilities.kv.apps.forgejo-queue = {
              user = owner;
              group = group;
              database = "forgejo-queue";
              prefix = "all";
              permissions = [
                selfLib.capabilities.kv.permissions.read
                selfLib.capabilities.kv.permissions.write
                selfLib.capabilities.kv.permissions.connection
                selfLib.capabilities.kv.permissions.keyspace
              ];
            };

            toh.capabilities.email.apps.forgejo = {
              user = owner;
              group = group;
            };

            # NOTE: Forgejo sends no PKCE challenge to Authelia, which then refuses
            # every login; it is a confidential client with a secret, and the
            # to-do list has the question of why
            toh.capabilities.oidc.apps.forgejo = {
              user = owner;
              group = group;
              pkce = false;
              redirectUris = [
                (makeHttpProxyUrl { path = "user/oauth2/forgejo/callback"; })
              ];
            };

            toh.programs.pki.installCa = true;

            toh.services.forgejo.createUserGroup = true;
          })
          (lib.mkIf cfg.init.enable {
            # NOTE: Forgejo reads its login sources only when it starts, so one
            # that started before the source existed answers its callback with
            # "no provider"; the source goes in through the database before
            # Forgejo starts, on every machine, and a Forgejo still starts when
            # it fails, since git works without the login
            systemd.services.forgejo = lib.mkIf cfg.enable {
              wants = [ "forgejo-auth.service" ];
              after = [ "forgejo-auth.service" ];
            };

            systemd.services.forgejo-auth = {
              path = [ forgejoInit ];
              script = "forgejo-init auth";
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                User = owner;
                Group = group;
                TimeoutStartSec = "infinity";
                Restart = "on-failure";
              };
            };

            systemd.services.forgejo-actions = selfLib.systemd.dependsOn [ "forgejo.service" ] // {
              path = [ forgejoInit ];
              script = "forgejo-init actions";
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                User = owner;
                Group = group;
                TimeoutStartSec = "infinity";
                Restart = "on-failure";
              };
            };

            systemd.targets.toh-git-online = selfLib.systemd.boundTo [
              "forgejo-auth.service"
              "forgejo-actions.service"
            ];

            sops.secrets = lib.mkMerge (
              builtins.map (machine: {
                "forgejo-runner-machine-${machine.name}-secret" = {
                  inherit owner group;
                  mode = selfLib.sops.modes.private;
                };
              }) runnerMachines
            );

            # NOTE: the secrets themselves are made by the runner service, in
            # the steps of the run under the same key, because the steps of a
            # key have to be the same on every machine that gives it
            cryl.machineSteps.forgejo-runners = [
              (selfLib.cryl.fromRun (
                builtins.listToAttrs (
                  builtins.map (machine: {
                    name = "forgejo-runner-machine-${machine.name}-secret";
                    value = "forgejo-runner-machine-${machine.name}-secret";
                  }) runnerMachines
                )
              ))
            ];

            toh.services.forgejo.createUserGroup = true;
          })
        ];
      };
  };
}
