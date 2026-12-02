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

        anyMachines = selfLib.cluster.anyServiceMachines config "synapse";

        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.synapse.endpoint;

        kvInstance = config.toh.meta.kv.instances.synapse;

        serviceTargets = [
          "toh-database-online.target"
          "toh-filesystem-online.target"
          "toh-kv-online.target"
        ];
        serviceDependencies = [ "synapse-config.service" ] ++ serviceTargets;
      in
      {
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
          (lib.mkIf anyMachines {
            toh.meta.chat = {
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
                server_name = config.toh.meta.chat.serverName;
                public_baseurl = config.toh.meta.chat.url;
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
                  host = config.toh.meta.kv.host;
                  port = config.toh.meta.kv.port;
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
            toh.leases.synapse.services = [ "matrix-synapse" ];

            systemd.services.matrix-synapse = selfLib.systemd.dependsOn serviceDependencies;

            systemd.targets.toh-chat-online = selfLib.systemd.follows [ "toh-lease-synapse.service" ];

            networking.firewall.allowedTCPPorts = [
              cfg.port
              cfg.replicationPort
            ];

            toh.meta.backends.synapse = {
              endpoint.http = {
                port = cfg.port;
              };
              health.endpoint.http = {
                port = cfg.port;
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
                port = cfg.replicationPort;
                layer7Protocol = "http";
              };
              health.endpoint.tcp.port = cfg.replicationPort;
            };

            toh.services.synapse.createUserGroup = true;
          })
        ];
      };
  };
}
