{ selfLib, ... }:

{
  self.nixosModules.services-synapse-init = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.synapse;

        dbConfig = config.toh.capabilities.database;
        dbInstance = config.toh.capabilities.database.instances.synapse;

        secrets = config.sops.secrets;

        owner = "matrix-synapse";
        group = "matrix-synapse";

        # NOTE: Synapse refuses a database that was not made with this locale
        databaseLocale = "C";

        databaseName =
          if dbConfig.protocol == "postgresql" then
            "psycopg2"
          else
            builtins.throw "Synapse database type not supported";

        script = pkgs.harasPackages.writeNushellApplication {
          name = "synapse-config";
          text = pkgs.harasPackages.renderMustacheText {
            name = "synapse-config-text";
            text = builtins.readFile ./init.nu;
            vars = {
              TOH_SYNAPSE_CONFIG = builtins.toJSON {
                inherit owner group;
                path = cfg.config.path;
                signingKeyPath = cfg.config.signingKeyPath;
                signingKeyVersion = cfg.config.signingKeyVersion;
                database = {
                  name = databaseName;
                  args = {
                    user = dbInstance.dbUser;
                    database = dbInstance.dbName;
                    host = dbConfig.host;
                    port = dbConfig.port;
                    sslmode = "verify-full";
                    sslrootcert = dbInstance.ssl.ca;
                    sslcert = dbInstance.ssl.crt;
                    sslkey = dbInstance.ssl.key;
                    connect_timeout = dbInstance.parameters.connect_timeout;
                  };
                };
                passwordPath = dbInstance.password;
                registrationSecretPath = secrets."synapse-registration-shared-secret".path;
                macaroonSecretPath = secrets."synapse-macaroon-secret-key".path;
                replicationSecretPath = secrets."synapse-worker-replication-secret".path;
                signingSeedPath = secrets."synapse-signing-key-seed".path;
              };
            };
          };
        };
      in
      {
        options.toh.services.synapse = {
          config = {
            path = lib.mkOption {
              type = lib.types.path;
              default = "/run/secrets/synapse-config.yaml";
              description = ''
                Where the config with the secrets of Synapse is written when the
                main process starts.
              '';
            };

            signingKeyPath = lib.mkOption {
              type = lib.types.path;
              default = "/run/secrets/synapse-signing-key";
              description = "Where the signing key of the server is written.";
            };

            signingKeyVersion = lib.mkOption {
              type = lib.types.str;
              default = "toh";
              description = "The version in the signing key, which Synapse shows in signatures.";
            };
          };

          media.path = lib.mkOption {
            type = lib.types.path;
            default = "/var/lib/matrix-synapse/media_store";
            description = ''
              Where Synapse keeps uploaded media. It is a CephFS mount, because
              the main process moves between machines.
            '';
          };
        };

        config = lib.mkIf cfg.enable {
          systemd.services.synapse-config = {
            description = "Synapse config with secrets";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
            };
            script = lib.getExe script;
          };

          toh.capabilities.database.apps.synapse = {
            user = owner;
            group = group;
            dbLocale = databaseLocale;
          };

          # NOTE: the port is unique in the cluster, so it is also a database
          # of the key-value store that no other app uses, like Forgejo does
          toh.capabilities.kv.databases.register.${builtins.toString cfg.port} = "synapse";

          toh.capabilities.kv.apps.synapse = {
            user = owner;
            group = group;
            database = "synapse";
            prefix = "all";
            # NOTE: the workers talk to each other over channels named after
            # the server
            channels = config.toh.capabilities.chat.serverName;
            permissions = [
              selfLib.capabilities.kv.permissions.read
              selfLib.capabilities.kv.permissions.write
              selfLib.capabilities.kv.permissions.keyspace
              selfLib.capabilities.kv.permissions.connection
              selfLib.capabilities.kv.permissions.pubsub
            ];
          };

          toh.capabilities.filesystem.mounts.${cfg.media.path} = {
            user = owner;
            group = group;
            mode = "0750";
          };

          sops.secrets = {
            "synapse-registration-shared-secret" = {
              inherit owner group;
              mode = selfLib.sops.modes.private;
            };
            "synapse-macaroon-secret-key" = {
              inherit owner group;
              mode = selfLib.sops.modes.private;
            };
            "synapse-worker-replication-secret" = {
              inherit owner group;
              mode = selfLib.sops.modes.private;
            };
            "synapse-signing-key-seed" = {
              inherit owner group;
              mode = selfLib.sops.modes.private;
            };
          };

          cryl.machineSteps.synapse = [
            (selfLib.cryl.fromRun {
              "synapse-registration-shared-secret" = "synapse-registration-shared-secret";
              "synapse-macaroon-secret-key" = "synapse-macaroon-secret-key";
              "synapse-worker-replication-secret" = "synapse-worker-replication-secret";
              "synapse-signing-key-seed" = "synapse-signing-key-seed";
            })
          ];

          cryl.runSteps.synapse = lib.mkBefore [
            {
              step = "key";
              name = "synapse-registration-shared-secret";
              characters = 64;
            }
            {
              step = "key";
              name = "synapse-macaroon-secret-key";
              characters = 64;
            }
            {
              step = "key";
              name = "synapse-worker-replication-secret";
              characters = 64;
            }
            {
              step = "key";
              name = "synapse-signing-key-seed";
              characters = 64;
            }
          ];

          toh.programs.pki.installCa = true;
        };
      };
  };
}
