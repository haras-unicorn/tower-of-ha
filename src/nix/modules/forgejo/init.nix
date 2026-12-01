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

        oidcConfig = config.toh.meta.oidc;
        oidcClient = config.toh.meta.oidc.clients.forgejo;

        forgejoCfg = config.services.forgejo;
        configFile = cfg.config.path;

        owner = "forgejo";
        group = "forgejo";

        dbInstance = config.toh.meta.database.instances.forgejo;

        runnerMachines = builtins.filter (
          machine: machine.config.toh.services.forgejo.runner.enable
        ) config.toh.meta.cluster.machineList;
      in
      {
        options.toh.services = {
          forgejo = {
            init = {
              enable = lib.mkEnableOption "Forgejo initialization" // {
                default = cfg.enable;
              };
            };
          };
        };

        config = lib.mkIf cfg.init.enable {
          toh.overlays = lib.mkMerge [
            (selfLib.cli.makeOverlays {
              name = "forgejo-auth";
              runtimeInputs = pkgs: [
                forgejoCfg.package
              ];
              textFile = ./auth.nu;
              textVariables = {
                TOH_FORGEJO_CONFIG = configFile;
                TOH_FORGEJO_OAUTH_BASE_URL = oidcConfig.baseUrl;
                TOH_FORGEJO_OAUTH_CLIENT_SECRET = oidcClient.clientSecret;
              };
            })
            (selfLib.cli.makeOverlays {
              name = "forgejo-actions";
              runtimeInputs = pkgs: [
                forgejoCfg.package
                pkgs.usql
              ];
              textFile = ./actions.nu;
              textVariables = {
                TOH_FORGEJO_CONFIG = configFile;
                TOH_FORGEJO_DB_INSTANCE = builtins.toJSON dbInstance;
                TOH_FORGEJO_RUNNERS = builtins.toJSON (
                  builtins.map (machine: {
                    name = machine.name;
                    secret = config.toh.meta.sops.secrets."forgejo-runner-machine-${machine.name}-secret".path;
                  }) runnerMachines
                );
              };
            })
          ];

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
            path = [ pkgs.tohPackages.forgejo-auth ];
            script = "forgejo-auth";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              User = owner;
              Group = group;
              TimeoutStartSec = "infinity";
              Restart = "on-failure";
            };
          };

          systemd.services.forgejo-actions = {
            after = [ "forgejo.service" ];
            requires = [ "forgejo.service" ];
            path = [ pkgs.tohPackages.forgejo-actions ];
            script = "forgejo-actions";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              User = owner;
              Group = group;
              TimeoutStartSec = "infinity";
              Restart = "on-failure";
            };
          };

          systemd.targets.toh-git-online = {
            wantedBy = [
              "forgejo-auth.service"
              "forgejo-actions.service"
            ];
            bindsTo = [
              "forgejo-auth.service"
              "forgejo-actions.service"
            ];
            after = [
              "forgejo-auth.service"
              "forgejo-actions.service"
            ];
          };

          toh.meta.sops.secrets = lib.mkMerge (
            builtins.map (machine: {
              "forgejo-runner-machine-${machine.name}-secret" = {
                inherit owner group;
                mode = "0400";
              };
            }) runnerMachines
          );

          toh.meta.cryl.machine = [
            {
              "forgejo-runners" = {
                generations = builtins.map (machine: {
                  generator = "copy";
                  arguments = {
                    from = "cluster/forgejo-runner-machine-${machine.name}-secret";
                    to = "forgejo-runner-machine-${machine.name}-secret";
                  };
                }) runnerMachines;
              };
            }
          ];

          toh.meta.cryl.cluster = [
            {
              "forgejo-runners" = {
                generations = builtins.map (machine: {
                  generator = "script";
                  arguments = {
                    name = "forgejo-runner-machine-${machine.name}-secret-script";
                    text = ''
                      openssl rand -hex 20
                        | str trim
                        | save -f forgejo-runner-machine-${machine.name}-secret
                    '';
                  };
                }) runnerMachines;
              };
            }
          ];

          toh.services.forgejo.createUserGroup = true;
        };
      };
  };
}
