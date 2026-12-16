{ selfLib, ... }:

{
  self.nixosModules.services-samba-apps = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.samba;

        inherit
          (selfLib.apps.ofCapability config {
            service = "samba";
            capability = "share";
          })
          clusterApps
          mergeByClusterApps
          mergeByMachineApps
          ;

        users = builtins.map (
          { name, ... }:
          {
            inherit name;
            password = config.toh.meta.sops.secrets."samba-app-${name}-pass".path;
          }
        ) clusterApps;

        script = pkgs.harasPackages.writeNushellApplication {
          name = "samba-apps";
          runtimeInputs = [ config.services.samba.package ];
          text = pkgs.harasPackages.renderMustacheText {
            name = "samba-apps-text";
            text = builtins.readFile ./apps.nu;
            vars = {
              TOH_SAMBA_USERS = builtins.toJSON users;
            };
          };
        };
      in
      {
        options.toh.services.samba.apps = {
          directory = lib.mkOption {
            type = lib.types.str;
            default = "/srv/share";
            description = ''
              Where the Samba machines mount the files of the shares of the
              apps, one directory per app.
            '';
          };

          retrySeconds = lib.mkOption {
            type = lib.types.ints.positive;
            default = 5;
            description = "Seconds between tries to set the Samba passwords of the apps.";
          };
        };

        config = {
          toh.capabilities.share.shares = mergeByMachineApps (
            { name, ... }:
            {
              ${name} = {
                inherit name;
                user = name;
                password = config.toh.meta.sops.secrets."samba-${name}-pass".path;
              };
            }
          );

          # NOTE: the secret of an app has the key it has in the cluster on
          # the machines of the app, so the CLI reads it by one key from
          # OpenBao and from sops
          toh.capabilities.share.logins = lib.mkIf (selfLib.implementing.provides config "share" "samba") (
            builtins.listToAttrs (
              builtins.map (
                { name, ... }:
                {
                  inherit name;
                  value = {
                    share = name;
                    password = "samba-${name}-pass";
                  };
                }
              ) clusterApps
            )
          );

          users.groups = mergeByClusterApps ({ name, ... }: { ${name} = { }; });
          users.users = mergeByClusterApps (
            { name, ... }:
            {
              ${name} = {
                isSystemUser = true;
                group = name;
              };
            }
          );

          toh.capabilities.filesystem.mounts = mergeByClusterApps (
            { name, ... }:
            {
              "${cfg.apps.directory}/${name}" = {
                user = name;
                group = name;
                share.name = name;
              };
            }
          );

          # NOTE: every Samba machine keeps its own passwords, so every machine
          # sets them, and a machine that takes over the lease has them already
          systemd.services.samba-users = lib.mkIf (cfg.enable && clusterApps != [ ]) {
            description = "Samba users of the apps";
            wantedBy = [ "samba.target" ];
            partOf = [ "samba.target" ];
            before = [ "samba-smbd.service" ];
            unitConfig.StartLimitIntervalSec = 0;
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              Restart = "on-failure";
              RestartSec = cfg.apps.retrySeconds;
            };
            script = lib.getExe script;
          };

          toh.meta.sops.secrets = lib.mkMerge [
            (mergeByClusterApps (
              { name, ... }:
              {
                "samba-app-${name}-pass" = {
                  mode = "0400";
                };
              }
            ))
            (mergeByMachineApps (
              { name, ... }@app:
              {
                "samba-${name}-pass" = {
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
                  "samba-app-${name}-pass" = {
                    generations = [
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/samba-${name}-pass";
                          to = "samba-app-${name}-pass";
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
                  "samba-${name}-pass" = {
                    generations = [
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/samba-${name}-pass";
                          to = "samba-${name}-pass";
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
                "samba-${name}" = {
                  generations = [
                    {
                      generator = "key";
                      arguments = {
                        name = "samba-${name}-pass";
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
