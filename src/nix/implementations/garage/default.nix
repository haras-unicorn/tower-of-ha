{ selfLib, ... }:

{
  self.nixosModules.services-garage = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.garage;

        garageMachines = selfLib.cluster.serviceMachines config "garage";
        numberOfMachines = builtins.length garageMachines;
        replicationFactor =
          if numberOfMachines == 1 then
            1
          else if numberOfMachines == 2 then
            2
          else
            3;

        s3Port = cfg.s3Port;
        webPort = cfg.webPort;
        adminPort = cfg.adminPort;
        rpcPort = cfg.rpcPort;

        owner = selfLib.services.garage.user;
        group = selfLib.services.garage.group;

        rpcSecret = config.toh.meta.sops.secrets."garage-rpc-secret".path;

        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.garage.endpoint;

        webProxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.garage-web.endpoint;
      in
      {
        imports = [ (selfLib.implementing.follow "s3" "garage") ];

        options.toh.services = {
          garage = {
            enable = lib.mkEnableOption "Garage S3 storage";

            createUserGroup = lib.mkEnableOption "garage user and group";

            retries = selfLib.nushell.retriesOption;

            s3Port = lib.mkOption {
              type = lib.types.port;
              default = 3900;
              description = "Port of the S3 API of Garage.";
            };

            rpcPort = lib.mkOption {
              type = lib.types.port;
              default = 3901;
              description = "Port on which the Garage nodes talk to each other.";
            };

            webPort = lib.mkOption {
              type = lib.types.port;
              default = 3902;
              description = "Port that serves the buckets as web sites.";
            };

            adminPort = lib.mkOption {
              type = lib.types.port;
              default = 3903;
              description = "Port of the admin API of Garage.";
            };

            backupUser = lib.mkOption {
              type = lib.types.str;
              default = "admin";
              description = ''
                The user that backs up and restores the buckets through the
                CLI, which may read and write every bucket of the cluster.
              '';
            };

            capacityInMB = lib.mkOption {
              type = lib.types.ints.unsigned;
              default = 1024;
              description = "Storage capacity in MB to assign to each garage node";
            };

            rpcTimeout = lib.mkOption {
              type = lib.types.ints.positive;
              default = 10;
              description = ''
                Seconds a Garage node waits for another one to answer before it
                gives up on it. A read asks only as many nodes as it needs, the
                fastest first, so a node that froze costs a read this long before
                the next one is asked. Keep it well under the idle timeout of the
                proxy, which ends a request that is quiet for that long.
              '';
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.createUserGroup {
            users.groups.${group} = { };

            users.users.${owner} = {
              inherit group;
              isSystemUser = true;
            };
          })
          (lib.mkIf (selfLib.implementing.provides config "s3" "garage") {
            toh.capabilities.s3 = {
              protocol = "s3";
              host = proxyAttrs.host;
              port = proxyAttrs.port;
              region = config.toh.meta.locality.region;
              backup.user = cfg.backupUser;
            };
          })
          (lib.mkIf cfg.enable {
            virtualisation.diskSize = 1024 * (cfg.capacityInMB + 16);

            environment.systemPackages = [
              config.services.garage.package
              pkgs.s3cmd
            ];

            services.garage = {
              enable = true;
              package = pkgs.garage_2;

              extraEnvironment = {
                GARAGE_CONFIG_FILE = "/run/secrets/garage.toml";
                # NOTE: the layout version module of Garage logs so much below
                # error that it buries the rest of the log
                RUST_LOG = "garage=warn,garage_rpc::layout::version=error";
              };

              settings = {
                replication_factor = replicationFactor;
                consistency_mode = "consistent";
                rpc_timeout_msec = cfg.rpcTimeout * 1000;

                rpc_secret_file = rpcSecret;
                rpc_bind_addr = "${config.toh.meta.network.ip}:${builtins.toString rpcPort}";
                rpc_public_addr = "${config.toh.meta.network.ip}:${builtins.toString rpcPort}";

                s3_api = {
                  api_bind_addr = "${config.toh.meta.network.ip}:${builtins.toString s3Port}";
                  s3_region = config.toh.meta.locality.region;
                  root_domain = ".${proxyAttrs.host}";
                };

                s3_web = {
                  bind_addr = "${config.toh.meta.network.ip}:${builtins.toString webPort}";
                  root_domain = ".${webProxyAttrs.host}";
                };

                admin = {
                  api_bind_addr = "${config.toh.meta.network.ip}:${builtins.toString adminPort}";
                  admin_token_file = config.toh.meta.sops.secrets."garage-admin-token".path;
                };
              };
            };

            toh.meta.ports.tcp.register = {
              ${builtins.toString s3Port} = "garage-s3";
              ${builtins.toString webPort} = "garage-web";
              ${builtins.toString adminPort} = "garage-admin";
              ${builtins.toString rpcPort} = "garage-rpc";
            };

            networking.firewall.allowedTCPPorts = [
              s3Port
              webPort
              adminPort
              rpcPort
            ];

            systemd.services.garage-config = {
              description = "Garage config file generation";
              wantedBy = [ "garage.service" ];
              before = [ "garage.service" ];
              unitConfig.ConditionPathExists = config.toh.meta.sops.secrets."garage-node-key".path;
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              script = lib.getExe (
                pkgs.harasPackages.writeNushellApplication {
                  name = "garage-config";
                  text = ''
                    open -r ${config.toh.meta.sops.secrets."garage-node-key".path}
                      | decode hex
                      | save -fr /run/secrets/garage-node-key-decoded
                    chown ${owner}:${group} /run/secrets/garage-node-key-decoded
                    chmod 0400 /run/secrets/garage-node-key-decoded

                    open -r ${config.toh.meta.sops.secrets."garage-node-id".path}
                      | decode hex
                      | save -fr /run/secrets/garage-node-id-decoded
                    chown ${owner}:${group} /run/secrets/garage-node-id-decoded
                    chmod 0400 /run/secrets/garage-node-id-decoded

                    mkdir "${config.services.garage.settings.metadata_dir}"
                    chown ${owner}:${group} "${config.services.garage.settings.metadata_dir}"
                    chmod 0750 "${config.services.garage.settings.metadata_dir}"
                    (ln -sf
                      /run/secrets/garage-node-key-decoded
                      "${config.services.garage.settings.metadata_dir}/node_key")
                    (ln -sf
                      /run/secrets/garage-node-id-decoded
                      "${config.services.garage.settings.metadata_dir}/node_key.pub")

                    open -r ${config.toh.meta.sops.secrets."garage-bootstrap-peers".path} /etc/garage.toml
                      | str join "\n"
                      | save -fr /run/secrets/garage.toml
                    chown ${owner}:${group} /run/secrets/garage.toml
                    chmod 600 /run/secrets/garage.toml
                  '';
                }
              );
            };

            systemd.services.garage = {
              serviceConfig = {
                DynamicUser = lib.mkForce false;
                User = lib.mkForce owner;
                Group = lib.mkForce group;
              };
            }
            // selfLib.systemd.follows [
              "toh-network-online.target"
              "toh-time-synchronized.target"
            ];

            systemd.targets.toh-s3-online = selfLib.systemd.boundTo [ "garage.service" ];

            programs.rust-motd.settings.service_status.Garage = "garage";

            toh.meta.backends.garage = {
              endpoint.tcp = {
                port = "garage-s3";
                layer7Protocol = "s3";
              };
              health.endpoint.http = {
                port = "garage-admin";
                path = "/health";
              };
            };

            toh.meta.backends.garage-web = {
              endpoint.http = {
                port = "garage-web";
              };
              health.endpoint.http = {
                port = "garage-admin";
                path = "/health";
              };
            };

            toh.meta.sops.secrets."garage-rpc-secret" = {
              inherit owner group;
              mode = "0400";
            };

            toh.meta.sops.secrets."garage-admin-token" = {
              inherit owner group;
              mode = "0400";
            };

            toh.meta.sops.secrets."garage-node-key" = {
              inherit owner group;
              mode = "0400";
            };

            toh.meta.sops.secrets."garage-node-id" = {
              inherit owner group;
              mode = "0400";
            };

            toh.meta.sops.secrets."garage-bootstrap-peers" = {
              inherit owner group;
              mode = "0400";
            };

            toh.meta.cryl.machine = [
              {
                garage = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/garage-rpc-secret";
                        to = "garage-rpc-secret";
                      };
                    }
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/garage-admin-token";
                        to = "garage-admin-token";
                      };
                    }
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/garage-node-key-${config.toh.meta.machine.name}";
                        to = "garage-node-key";
                      };
                    }
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/garage-node-id-${config.toh.meta.machine.name}";
                        to = "garage-node-id";
                      };
                    }
                  ];
                };
              }
              {
                "garage-bootstrap-peers" = {
                  generations = [
                    {
                      generator = "mustache";
                      arguments = {
                        name = "garage-bootstrap-peers";
                        renew = true;
                        listing = {
                          type = "map";
                          value = builtins.listToAttrs (
                            builtins.map (machine: {
                              name = "NODE_ID_${lib.toUpper machine.name}";
                              value = "cluster/garage-node-id-${machine.name}";
                            }) garageMachines
                          );
                        };
                        template =
                          let
                            peers = lib.concatMapStringsSep "\n" (
                              machine:
                              "\""
                              + "{{{NODE_ID_${lib.toUpper machine.name}}}}"
                              + "@${machine.meta.network.ip}"
                              + ":${builtins.toString rpcPort}"
                              + "\","
                            ) garageMachines;
                          in
                          ''
                            bootstrap_peers = [
                              ${selfLib.strings.indentTail "  " peers}
                            ]
                          '';
                      };
                    }
                  ];
                };
              }
            ];

            toh.meta.cryl.cluster = [
              {
                garage = {
                  generations = [
                    {
                      generator = "script";
                      arguments = {
                        name = "garage-rpc-secret-script";
                        renew = true;
                        text = "openssl rand -hex 32 | save -f garage-rpc-secret";
                      };
                    }
                    {
                      generator = "key";
                      arguments = {
                        name = "garage-admin-token";
                      };
                    }
                  ];
                };
              }
            ]
            ++ builtins.map (machine: {
              "garage-node-${machine.name}" = {
                generations = [
                  {
                    generator = "script";
                    arguments = {
                      name = "garage-node-key-${machine.name}-script";
                      renew = true;
                      text = ''
                        let init = openssl genpkey -algorithm ed25519
                        let private = $init | openssl pkey -outform DER | tail -c 32
                        let public = $init | openssl pkey -pubout -outform DER | tail -c 32
                        let key = $private | bytes add --end $public | encode hex
                        let id = $public | encode hex
                        $key | save -f garage-node-key-${machine.name}
                        $id | save -f garage-node-id-${machine.name}
                      '';
                    };
                  }
                ];
              };
            }) garageMachines;

            toh.services.garage.createUserGroup = true;

            toh.services.garage.users.admin = {
              user = owner;
              group = group;
              installSecrets = true;
            };
          })
        ];
      };
  };
}
