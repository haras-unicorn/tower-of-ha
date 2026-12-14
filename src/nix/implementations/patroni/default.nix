{ selfLib, ... }:

{
  self.nixosModules.services-patroni = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.patroni;

        postgresqlPackage = pkgs.postgresql_18;

        subnetAttrs = config.toh.meta.network.subnet;
        subnetCidr = "${subnetAttrs.ip}/${builtins.toString subnetAttrs.bits}";

        postgresPort = cfg.postgresPort;
        patroniPort = cfg.patroniPort;

        etcdProxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.etcd.endpoint;
        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.postgresql.endpoint;

        owner = config.systemd.services.patroni.serviceConfig.User;
        group = config.systemd.services.patroni.serviceConfig.Group;

        leaf =
          name:
          selfLib.programs.pki.tlsLeaf {
            inherit name;
            commonName = proxyAttrs.host;
            sans = [
              proxyAttrs.host
              config.toh.meta.network.ip
              "localhost"
              "127.0.0.1"
            ];
          };
      in
      {
        imports = [ (selfLib.implementing.follow "database" "patroni") ];

        options.toh.services = {
          patroni = {
            enable = lib.mkEnableOption "Patroni";

            createUserGroup = lib.mkEnableOption "patroni user and group";

            retries = selfLib.nushell.retriesOption;

            postgresPort = lib.mkOption {
              type = lib.types.port;
              default = 5432;
              description = "Port of the PostgreSQL server that Patroni runs.";
            };

            patroniPort = lib.mkOption {
              type = lib.types.port;
              default = 8008;
              description = "Port of the REST API of Patroni.";
            };

            softwareWatchdog = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = ''
                Whether Patroni requires the softdog watchdog, which resets a
                machine whose Patroni hangs while it holds the leader lock.
                Turn it off only where there is no `/dev/watchdog`, like in
                containers.
              '';
            };

            connectTimeout = lib.mkOption {
              type = lib.types.ints.positive;
              default = 5;
              description = ''
                Seconds an app waits for one proxy address of the database to
                answer before it tries the next. A machine that was cut off
                drops what it gets without an answer, so without this an app
                waits minutes on it.
              '';
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.createUserGroup {
            users.groups.${config.services.patroni.group} = { };

            users.users.${config.services.patroni.user} = {
              group = config.services.patroni.group;
              isSystemUser = true;
            };
          })
          (lib.mkIf (selfLib.implementing.provides config "database" "patroni") {
            toh.capabilities.database = {
              protocol = "postgresql";
              host = proxyAttrs.host;
              port = proxyAttrs.port;
              backup = {
                user = selfLib.services.patroni.superusers.superuser;
                skip = [ "__toh_initialization" ];
                tools = postgresqlPackage;
              };
            };
          })
          (lib.mkIf cfg.enable {
            services.patroni = {
              enable = true;
              inherit postgresqlPackage;
              scope = "toh";
              name = config.toh.meta.machine.name;
              namespace = "/toh/patroni";
              nodeIp = config.toh.meta.network.ip;
              softwareWatchdog = cfg.softwareWatchdog;
              postgresqlPort = postgresPort;
              restApiPort = patroniPort;
              settings = {
                bootstrap = {
                  # NOTE: a commit returns only once a replica has it too, and
                  # without a replica the leader takes no writes, because every
                  # confirmed write survives a failover (docs/design.md); the
                  # old leader rewinds to join again as a replica
                  dcs = {
                    synchronous_mode = true;
                    synchronous_mode_strict = true;
                    postgresql.use_pg_rewind = true;
                  };
                  initdb = [
                    "encoding=UTF8"
                    "data-checksums"
                  ];
                };

                log = {
                  deduplicate_heartbeat_logs = true;
                };

                etcd3 = {
                  host = "${etcdProxyAttrs.host}:${builtins.toString etcdProxyAttrs.port}";
                  protocol = etcdProxyAttrs.protocol;
                  cacert = config.toh.meta.sops.secrets."patroni-etcd-ca".path;
                  cert = config.toh.meta.sops.secrets."patroni-etcd-public".path;
                  key = config.toh.meta.sops.secrets."patroni-etcd-private".path;
                };

                restapi = {
                  certfile = config.toh.meta.sops.secrets."patroni-restapi-public".path;
                  keyfile = config.toh.meta.sops.secrets."patroni-restapi-private".path;
                };

                postgresql = {
                  pg_hba =
                    let
                      makeSuperuserAcl =
                        user: withReplication:
                        [
                          "hostssl all ${user} 127.0.0.1/32 cert"
                          "host all ${user} 127.0.0.1/32 scram-sha-256"
                          "local all ${user} scram-sha-256"
                          "hostnossl all ${user} ${subnetCidr} reject"
                          "hostssl all ${user} ${subnetCidr} cert"
                        ]
                        ++ lib.optionals withReplication [
                          "hostssl replication ${user} 127.0.0.1/32 cert"
                          "host replication ${user} 127.0.0.1/32 scram-sha-256"
                          "local replication ${user} scram-sha-256"
                          "hostnossl replication ${user} ${subnetCidr} reject"
                          "hostssl replication ${user} ${subnetCidr} cert"
                        ];

                      makeSubnetAclForDatabaseAndUser = database: user: [
                        "host ${database} ${user} 127.0.0.1/32 scram-sha-256"
                        "local ${database} ${user} scram-sha-256"
                        "hostnossl ${database} ${user} ${subnetCidr} reject"
                        "hostssl ${database} ${user} ${subnetCidr} scram-sha-256"
                      ];
                    in
                    makeSuperuserAcl selfLib.services.patroni.superusers.superuser false
                    ++ makeSuperuserAcl selfLib.services.patroni.superusers.replication true
                    ++ makeSuperuserAcl selfLib.services.patroni.superusers.rewind false
                    ++ makeSubnetAclForDatabaseAndUser "all" "all";

                  parameters = {
                    ssl = "on";
                    ssl_cert_file = config.toh.meta.sops.secrets."patroni-ssl-public".path;
                    ssl_key_file = config.toh.meta.sops.secrets."patroni-ssl-private".path;
                    ssl_ca_file = config.toh.meta.sops.secrets."patroni-ssl-ca".path;
                    log_line_prefix = "%m [%p] %a ";
                  };

                  authentication = builtins.listToAttrs (
                    lib.mapAttrsToList (name: user: {
                      inherit name;
                      value = {
                        username = user;
                        password = "file://${config.toh.services.patroni.users.${user}.password}";
                        sslmode = "verify-full";
                        sslcert = config.toh.services.patroni.users.${user}.crt;
                        sslkey = config.toh.services.patroni.users.${user}.key;
                        sslrootcert = config.toh.services.patroni.users.${user}.ca;
                      };
                    }) selfLib.services.patroni.superusers
                  );
                };
              };
            };

            # NOTE: Postgres puts its socket here, and under Patroni it runs as
            # patroni, so the directory has to belong to patroni
            systemd.tmpfiles.rules = [
              "d /run/postgresql 0755 patroni patroni -"
            ];

            toh.meta.ports.tcp.register = {
              ${builtins.toString postgresPort} = "patroni-postgres";
              ${builtins.toString patroniPort} = "patroni-api";
            };

            networking.firewall.allowedTCPPorts = [
              postgresPort
              patroniPort
            ];

            systemd.services.patroni = selfLib.systemd.follows [
              "toh-config-online.target"
              "toh-network-online.target"
              "toh-time-synchronized.target"
            ];

            systemd.targets.toh-database-online = selfLib.systemd.boundTo [ "patroni.service" ];

            programs.rust-motd.settings.service_status.Patroni = "patroni";

            toh.meta.backends.patroni = {
              endpoint.https = {
                port = "patroni-api";
              };
              health.endpoint.https = {
                port = "patroni-api";
                path = "health";
              };
            };

            toh.meta.backends.postgresql = {
              endpoint.tcp = {
                port = "patroni-postgres";
                layer7Protocol = "postgresql";
                sslTermination = "passthrough";
              };
              health.endpoint.https = {
                port = "patroni-api";
                path = "read-write";
              };
            };

            toh.meta.sops.secrets = lib.mkMerge [
              (selfLib.programs.pki.sopsSecrets {
                name = "patroni-etcd";
                ca = "patroni-etcd-ca";
                attrs = { inherit owner group; };
              })
              (selfLib.programs.pki.sopsSecrets {
                name = "patroni-restapi";
                attrs = { inherit owner group; };
              })
              (selfLib.programs.pki.sopsSecrets {
                name = "patroni-ssl";
                ca = "patroni-ssl-ca";
                attrs = { inherit owner group; };
              })
            ];

            toh.meta.cryl.machine = [
              {
                patroni = {
                  generations = builtins.map leaf [
                    "patroni-etcd"
                    "patroni-restapi"
                    "patroni-ssl"
                  ];
                };
              }
            ];

            toh.services.patroni.users = builtins.listToAttrs (
              builtins.map (name: {
                inherit name;
                value.installSecrets = true;
              }) (builtins.attrValues selfLib.services.patroni.superusers)
            );

            toh.programs.pki.generateCa = true;
          })
        ];
      };
  };
}
