{ selfLib, ... }:

{
  self.nixosModules.services-openbao = {
    flake = true;
    value =
      {
        pkgs,
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.openbao;

        port = cfg.port;

        clusterPort = cfg.clusterPort;

        # NOTE: database instead of raft because it eliminates the need
        # for a bootstrap node
        database = config.toh.capabilities.database;
        instance = database.instances.openbao;

        settingsFormat = pkgs.formats.json { };
        storageTemplate =
          if database.protocol == "postgresql" then
            settingsFormat.generate "openbao-storage-template" {
              storage.postgresql = {
                connection_url = "{{{DATABASE_OPENBAO_URL}}}";
                ha_enabled = true;
              };
            }
          else
            builtins.throw "Unsupported database protocol ${database.protocol} for openbao";
        runDirectory = "openbao";
        storageSettingsPath = "/run/${runDirectory}/storage.json";

        user = selfLib.services.openbao.user;
        group = selfLib.services.openbao.group;
      in
      {
        imports = [ (selfLib.implementing.follow "secrets" "openbao") ];

        options.toh.services = {
          openbao = {
            enable = lib.mkEnableOption "openbao";

            createUserGroup = lib.mkEnableOption "OpenBao user and group";

            retries = selfLib.nushell.retriesOption;

            port = lib.mkOption {
              type = lib.types.port;
              default = 8200;
              description = "Port of the API of OpenBao.";
            };

            clusterPort = lib.mkOption {
              type = lib.types.port;
              default = 8201;
              description = "Port on which the OpenBao machines talk to each other.";
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.createUserGroup {
            users.groups.${group} = { };

            users.users.${selfLib.services.openbao.user} = {
              inherit group;
              isSystemUser = true;
            };
          })
          (lib.mkIf cfg.enable {
            services.openbao.enable = true;
            services.openbao.settings = {
              ui = true;
              api_addr = "http://${config.toh.meta.network.ip}:${builtins.toString port}";
              cluster_addr = "http://${config.toh.meta.network.ip}:${builtins.toString clusterPort}";
              listener.default = {
                type = "tcp";
                address = "${config.toh.meta.network.ip}:${builtins.toString port}";
                cluster_address = "${config.toh.meta.network.ip}:${builtins.toString clusterPort}";
                tls_disable = true;
              };
              seal."static" = {
                current_key_id = "openbao-unseal-key";
                current_key = "file://${config.toh.meta.sops.secrets."openbao-unseal-key".path}";
              };
            };
            services.openbao.extraArgs = [
              "-config"
              "${storageSettingsPath}"
            ];
            systemd.services.openbao = selfLib.systemd.follows [ "toh-database-online.target" ] // {
              path = [ pkgs.harasPackages.mustacheRenderer ];
              preStart = lib.getExe (
                pkgs.harasPackages.writeNushellApplication {
                  name = "openbao-render-storage-settings";
                  # NOTE: the renderer of haraspkgs 1.7 gives the file its
                  # mode before it writes the text, so with 400 it cannot write
                  # it; it writes with 600, and the mode is set after; it also
                  # reads a variable that names a file only when it is no
                  # symlink, which the url is, so the url is read here
                  text = ''
                    (mustache-renderer
                      --variables (
                        { DATABASE_OPENBAO_URL: (open --raw "${instance.url}") }
                        | to toml
                      )
                      --template "${storageTemplate}"
                      --out "${storageSettingsPath}"
                      --chmod 600)
                    chown "${user}:${group}" "${storageSettingsPath}"
                    chmod 400 "${storageSettingsPath}"
                  '';
                }
              );
              serviceConfig = {
                Restart = lib.mkForce "always";
                DynamicUser = lib.mkForce false;
                RuntimeDirectory = lib.mkForce runDirectory;
                User = user;
                Group = group;
              };
            };

            toh.meta.ports.tcp.register = {
              ${builtins.toString port} = "openbao";
              ${builtins.toString clusterPort} = "openbao-cluster";
            };

            networking.firewall.allowedTCPPorts = [
              clusterPort
              port
            ];

            toh.meta.backends.secrets = {
              endpoint.http = {
                port = "openbao";
              };
              health.endpoint.http = {
                port = "openbao";
                path = "v1/sys/health";
              };
            };

            # NOTE: a second address, for the init, whose health check also
            # passes while OpenBao is sealed or not initialized yet, since the
            # init has to reach it then and the address above only leads to
            # one that is ready
            toh.meta.backends.secrets-init = {
              endpoint.http = {
                port = "openbao";
              };
              health.endpoint.http = {
                port = "openbao";
                path = "v1/sys/health?activecode=200&standbycode=200&sealedcode=200&uninitcode=200";
              };
            };

            programs.rust-motd.settings = {
              service_status = {
                openbao = "openbao";
              };
            };

            toh.meta.sops.secrets."openbao-unseal-key" = {
              owner = user;
              group = group;
              mode = "0400";
            };

            toh.meta.cryl.machine = [
              {
                openbao = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/openbao-unseal-key";
                        to = "openbao-unseal-key";
                      };
                    }
                  ];
                };
              }
            ];

            toh.meta.cryl.cluster = [
              {
                openbao = {
                  generations = [
                    {
                      generator = "script";
                      arguments = {
                        name = "openbao-unseal-key";
                        text = "openssl rand -hex 32 | str trim | save -f openbao-unseal-key";
                      };
                    }
                  ];
                };
              }
            ];

            toh.capabilities.database.apps.openbao = {
              inherit user group;
              init.sql.script =
                if database.protocol == "postgresql" then
                  ''
                    create table if not exists openbao_kv_store (
                      parent_path text not null,
                      path        text,
                      key         text,
                      value       bytea,
                      constraint openbao_kv_store_pkey primary key (path, key)
                    );

                    create index if not exists openbao_kv_store_idx on openbao_kv_store (parent_path);

                    create table if not exists openbao_ha_locks (
                      ha_key                                      text not null,
                      ha_identity                                 text not null,
                      ha_value                                    text,
                      valid_until                                 timestamp with time zone not null,
                      constraint openbao_ha_locks_pkey primary key (ha_key)
                    );
                  ''
                else
                  builtins.throw "Unsupported database protocol ${database.protocol} for openbao";
            };
          })
        ];
      };
  };
}
