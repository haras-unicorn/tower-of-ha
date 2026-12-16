{ selfLib, ... }:

{
  self.nixosModules.services-synapse-apps = {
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

        owner = "matrix-synapse";
        group = "matrix-synapse";

        chatName = app: "toh-${app}";

        roomOf = app: "#${chatName app}:${config.toh.capabilities.chat.serverName}";

        inherit
          (selfLib.apps.ofCapability config {
            service = "synapse";
            capability = "chat";
          })
          clusterApps
          mergeByClusterApps
          mergeByMachineApps
          ;

        runsApps = cfg.enable && clusterApps != [ ];

        script = pkgs.harasPackages.writeNushellApplication {
          name = "synapse-apps";
          runtimeInputs = [ config.services.matrix-synapse.package ];
          text = pkgs.harasPackages.renderMustacheText {
            name = "synapse-apps-text";
            text = builtins.readFile ./apps.nu;
            vars = {
              TOH_SYNAPSE_APPS = builtins.toJSON {
                url = "http://${config.toh.meta.network.ip}:${builtins.toString cfg.port}";
                config = cfg.config.path;
                inherit (config.toh.capabilities.chat) serverName;
                users = builtins.map (
                  { name, invite, ... }:
                  {
                    name = chatName name;
                    alias = chatName name;
                    inherit invite;
                    password = config.toh.meta.sops.secrets."synapse-app-${name}-pass".path;
                  }
                ) clusterApps;
              };
            };
          };
        };
      in
      {
        options.toh.services.synapse.apps.retrySeconds = lib.mkOption {
          type = lib.types.ints.positive;
          default = 5;
          description = ''
            Seconds between tries to make the chat users and rooms of the apps,
            which fail until Synapse is up.
          '';
        };

        config = {
          toh.capabilities.chat.users = mergeByMachineApps (
            { name, ... }:
            {
              ${name} = {
                name = chatName name;
                password = config.toh.meta.sops.secrets."synapse-${name}-pass".path;
                room = roomOf name;
              };
            }
          );

          # NOTE: the secret of an app has the key it has in the cluster on
          # the machines of the app, so the CLI reads it by one key from
          # OpenBao and from sops
          toh.capabilities.chat.logins = lib.mkIf (selfLib.implementing.provides config "chat" "synapse") (
            builtins.listToAttrs (
              builtins.map (
                { name, ... }:
                {
                  inherit name;
                  value = {
                    name = chatName name;
                    room = roomOf name;
                    password = "synapse-${name}-pass";
                  };
                }
              ) clusterApps
            )
          );

          # NOTE: users and rooms are made through the main process, so the
          # lease holder makes them
          toh.capabilities.leasing.apps = lib.mkIf runsApps {
            synapse.services = [ "synapse-apps" ];
          };

          systemd.services.synapse-apps = lib.mkIf runsApps (
            selfLib.systemd.dependsOn [ "matrix-synapse.service" ]
            // {
              description = "Synapse chat users and rooms of the apps";
              unitConfig.StartLimitIntervalSec = 0;
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                User = owner;
                Group = group;
                Restart = "on-failure";
                RestartSec = cfg.apps.retrySeconds;
              };
              script = lib.getExe script;
            }
          );

          toh.meta.sops.secrets = lib.mkMerge [
            (mergeByClusterApps (
              { name, ... }:
              {
                "synapse-app-${name}-pass" = {
                  inherit owner group;
                  mode = "0400";
                };
              }
            ))
            (mergeByMachineApps (
              { name, ... }@app:
              {
                "synapse-${name}-pass" = {
                  owner = app.user;
                  group = app.group;
                  mode = "0400";
                };
              }
            ))
          ];

          toh.meta.cryl.machine = lib.mkMerge [
            (mergeByClusterApps (
              { name, ... }:
              [
                {
                  "synapse-app-${name}-pass" = {
                    generations = [
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/synapse-${name}-pass";
                          to = "synapse-app-${name}-pass";
                        };
                      }
                    ];
                  };
                }
              ]
            ))
            (mergeByMachineApps (
              { name, ... }:
              [
                {
                  "synapse-${name}-pass" = {
                    generations = [
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/synapse-${name}-pass";
                          to = "synapse-${name}-pass";
                        };
                      }
                    ];
                  };
                }
              ]
            ))
          ];

          toh.meta.cryl.cluster = mergeByClusterApps (
            { name, ... }:
            [
              {
                "synapse-${name}" = {
                  generations = [
                    {
                      generator = "key";
                      arguments = {
                        name = "synapse-${name}-pass";
                      };
                    }
                  ];
                };
              }
            ]
          );
        };
      };
  };
}
