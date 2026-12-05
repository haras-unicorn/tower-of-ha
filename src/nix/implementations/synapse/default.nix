{ selfLib, ... }:

{
  self.nixosModules.services-synapse = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.synapse;

        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.synapse.endpoint;

        kvInstance = config.toh.capabilities.kv.instances.synapse;

        serviceTargets = [
          "toh-database-online.target"
          "toh-filesystem-online.target"
          "toh-kv-online.target"
        ];
        serviceDependencies = [ "synapse-config.service" ] ++ serviceTargets;
      in
      {
        imports = [ (selfLib.implementing.follow "chat" "synapse") ];

        options.toh.services = {
          synapse = {
            enable = lib.mkEnableOption "Matrix Synapse";

            createUserGroup = lib.mkEnableOption "synapse user and group creation";

            port = lib.mkOption {
              type = lib.types.port;
              # NOTE: not the 8008 Synapse uses by default, Patroni has it
              default = 8090;
              description = "Port of the HTTP listener of the main process.";
            };

            replicationPort = lib.mkOption {
              type = lib.types.port;
              default = 8091;
              description = ''
                Port of the HTTP replication listener of the main process, which
                the workers call through the proxy.
              '';
            };

            federation = {
              allowedIpRanges = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                example = [ "192.168.1.0/24" ];
                description = ''
                  Address ranges that Synapse may federate with although they
                  are private. Synapse refuses private addresses by default, so
                  that other servers cannot make it reach into its own network.
                '';
              };

              trustedKeyServers = lib.mkOption {
                type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
                default = [ ];
                example = [ { server_name = "matrix.org"; } ];
                description = ''
                  Servers asked for the signing keys of other servers, as
                  `trusted_key_servers` of Synapse. Empty by default, so that
                  Synapse asks every server for its own keys and trusts no third
                  server, where Synapse would ask matrix.org.
                '';
              };
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.createUserGroup {
            users.groups.matrix-synapse = { };

            users.users.matrix-synapse = {
              group = "matrix-synapse";
              isSystemUser = true;
            };
          })
          (lib.mkIf (selfLib.implementing.provides config "chat" "synapse") {
            toh.capabilities.chat = {
              host = proxyAttrs.host;
              port = proxyAttrs.port;
            };
          })
          (lib.mkIf cfg.enable {
            services.matrix-synapse = {
              enable = true;
              withJemalloc = true;

              extraConfigFiles = [ cfg.config.path ];

              settings = {
                server_name = config.toh.capabilities.chat.serverName;
                public_baseurl = config.toh.capabilities.chat.url;
                # NOTE: other servers find the proxy through this file, because
                # without it they would look for the server on port 8448
                serve_server_wellknown = true;
                trusted_key_servers = cfg.federation.trustedKeyServers;
                ip_range_whitelist = cfg.federation.allowedIpRanges;

                enable_registration = false;
                report_stats = false;

                signing_key_path = cfg.config.signingKeyPath;
                media_store_path = cfg.media.path;

                redis = {
                  enabled = true;
                  host = config.toh.capabilities.kv.host;
                  port = config.toh.capabilities.kv.port;
                  dbid = kvInstance.database;
                  use_tls = true;
                  ca_file = kvInstance.ssl.ca;
                  certificate_file = kvInstance.ssl.crt;
                  private_key_file = kvInstance.ssl.key;
                  username = kvInstance.user;
                  password_path = kvInstance.password;
                };

                listeners = [
                  {
                    port = cfg.port;
                    bind_addresses = [ config.toh.meta.network.ip ];
                    type = "http";
                    tls = false;
                    x_forwarded = true;
                    resources = [
                      {
                        names = [
                          "client"
                          "federation"
                        ];
                        compress = false;
                      }
                    ];
                  }
                  {
                    port = cfg.replicationPort;
                    bind_addresses = [ config.toh.meta.network.ip ];
                    type = "http";
                    tls = false;
                    resources = [
                      {
                        names = [ "replication" ];
                        compress = false;
                      }
                    ];
                  }
                ];
              };
            };

            # NOTE: only one main process may run, and it keeps its data in
            # the database and on CephFS, so the machine that holds the lease
            # runs it and the others take over when that machine stops
            toh.capabilities.leasing.apps.synapse.services = [ "matrix-synapse" ];

            systemd.services.matrix-synapse = selfLib.systemd.dependsOn serviceDependencies;

            systemd.targets.toh-chat-online = selfLib.systemd.follows [ "toh-lease-synapse.service" ];

            toh.meta.ports.tcp.register = {
              ${builtins.toString cfg.port} = "synapse";
              ${builtins.toString cfg.replicationPort} = "synapse-replication";
            };

            networking.firewall.allowedTCPPorts = [
              cfg.port
              cfg.replicationPort
            ];

            toh.meta.backends.synapse = {
              endpoint.http = {
                port = "synapse";
              };
              health.endpoint.http = {
                port = "synapse";
                path = "/health";
              };
            };

            # NOTE: a TCP service and not an HTTP one, because the workers send
            # the name of the main process as the host header and not the proxy
            # address, so routing by host would find nothing; the replication
            # listener has no health path, so the proxy only checks that it
            # accepts connections, which only the lease holder does; it is plain
            # behind the proxy, like every other backend until the proxy
            # enforces TLS (invariant 4)
            toh.meta.backends.synapse-replication = {
              endpoint.tcp = {
                port = "synapse-replication";
                layer7Protocol = "http";
              };
              health.endpoint.tcp.port = "synapse-replication";
            };

            toh.services.synapse.createUserGroup = true;
          })
        ];
      };
  };

  # NOTE: the module names of the old files stay until the fourth pass, so the
  # tests import the modules in the same order (see todo.md)
  self.nixosModules.services-synapse-worker = {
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

        synapseCfg = config.services.matrix-synapse;
        mainUnit = config.systemd.services.matrix-synapse;

        replicationAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.synapse-replication.endpoint;

        serviceDependencies = [
          "synapse-config.service"
          "toh-database-online.target"
          "toh-kv-online.target"
        ];

        # NOTE: the paths the Synapse docs list for a generic worker, as
        # regular expressions for the whole path; logins, pagination, media
        # and inbound federation transactions stay on the main process
        clientPaths = [
          "/_matrix/client/(r0|v3)/sync"
          "/_matrix/client/(api/v1|r0|v3)/(events|initialSync)"
          "/_matrix/client/(api/v1|r0|v3)/rooms/[^/]+/initialSync"
          "/_matrix/client/versions"
          "/_matrix/client/(r0|v3|unstable)/(account/whoami|capabilities)"
          "/_matrix/client/(api/v1|r0|v3|unstable)/joined_rooms"
          "/_matrix/client/(api/v1|r0|v3|unstable)/rooms/.*/(joined_members|members|state|state/.*|context/.*|event/.*)"
          "/_matrix/client/(api/v1|r0|v3|unstable)/rooms/.*/(send|redact)(/.*)?"
          "/_matrix/client/(api/v1|r0|v3|unstable)/rooms/.*/(join|invite|leave|ban|unban|kick)"
          "/_matrix/client/(api/v1|r0|v3|unstable)/(join|knock|profile)/.*"
          "/_matrix/client/(api/v1|r0|v3|unstable)/directory/room/.*"
          "/_matrix/client/(r0|v3|unstable)/keys/(query|changes|claim)"
        ];

        federationPaths = [
          "/_matrix/federation/v1/version"
          "/_matrix/federation/v1/(event|state|state_ids|backfill|get_missing_events|query|make_join|make_leave|make_knock|send_knock|event_auth|timestamp_to_event|exchange_third_party_invite|user/devices|hierarchy)/.*"
          "/_matrix/federation/v1/publicRooms.*"
          "/_matrix/federation/(v1|v2)/(send_join|send_leave|invite)/.*"
          "/_matrix/key/v2/query.*"
        ];

        workerConfigFile = (pkgs.formats.yaml { }).generate "synapse-worker.yaml" {
          worker_app = "synapse.app.generic_worker";
          worker_name = "worker-${config.toh.meta.machine.name}";
          worker_log_config = synapseCfg.settings.log_config;
          worker_listeners = [
            {
              type = "http";
              port = cfg.worker.port;
              bind_addresses = [ config.toh.meta.network.ip ];
              x_forwarded = true;
              resources = [
                {
                  names = [
                    "client"
                    "federation"
                  ];
                  compress = false;
                }
              ];
            }
          ];
          # NOTE: the main process keeps the media, see the design
          enable_media_repo = false;
          # NOTE: the main process moves with the lease, so the worker reaches
          # it at its proxy address and not on a machine
          instance_map.main = {
            host = replicationAttrs.host;
            port = replicationAttrs.port;
            tls = true;
          };
        };

        configPaths = [
          synapseCfg.configFile
          workerConfigFile
        ]
        ++ synapseCfg.extraConfigFiles;
      in
      {
        options.toh.services.synapse.worker = {
          port = lib.mkOption {
            type = lib.types.port;
            default = 8092;
            description = "Port of the HTTP listener of the worker.";
          };

          restartSeconds = lib.mkOption {
            type = lib.types.ints.positive;
            default = 5;
            description = ''
              Seconds between starts of the worker, which fails until the main
              process has set up the database.
            '';
          };
        };

        config = lib.mkIf cfg.enable {
          # NOTE: our own unit and not a worker of the nixpkgs module, because
          # those need the main process on the same machine; it runs with the
          # allocator and the hardening of the main process
          systemd.services.matrix-synapse-worker = {
            description = "Synapse worker";
            wantedBy = [ "multi-user.target" ];
            after = serviceDependencies;
            requires = serviceDependencies;
            inherit (mainUnit) environment;
            unitConfig.StartLimitIntervalSec = 0;
            serviceConfig = mainUnit.serviceConfig // {
              ExecStart =
                "${synapseCfg.package}/bin/synapse_worker"
                + lib.concatMapStrings (path: " --config-path ${path}") configPaths
                + " --keys-directory ${synapseCfg.dataDir}";
              RestartSec = cfg.worker.restartSeconds;
            };
          };

          toh.meta.ports.tcp.register.${builtins.toString cfg.worker.port} = "synapse-worker";

          networking.firewall.allowedTCPPorts = [ cfg.worker.port ];

          toh.meta.backends.synapse-worker = {
            endpoint.http = {
              port = "synapse-worker";
              route = {
                service = "synapse";
                paths = builtins.map (regex: { inherit regex; }) (clientPaths ++ federationPaths);
              };
            };
            health.endpoint.http = {
              port = "synapse-worker";
              path = "/health";
            };
          };
        };
      };
  };
}
