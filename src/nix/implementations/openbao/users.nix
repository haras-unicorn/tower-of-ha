{ selfLib, ... }:

{
  self.nixosModules.services-openbao-users = {
    flake = true;
    value =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.openbao;

        user = selfLib.services.openbao.user;
        group = selfLib.services.openbao.group;

        anyMachines = selfLib.cluster.anyServiceMachines config "openbao";

        hours = 2;
        refreshHours = hours / 2;

        openbaoUsers = selfLib.nushell.makeApplication pkgs {
          name = "openbao-users";
          runtimeInputs = [
            pkgs.openbao
            pkgs.ipcalc
            pkgs.rustscan
            pkgs.curl
          ];
          textFile = ./users.nu;
          textVariables = {
            TOH_OPENBAO_KEYS_MOUNT = config.toh.capabilities.secrets.keys.mount;
            TOH_OPENBAO_AGE_PATH = config.toh.capabilities.secrets.files.age;
            TOH_OPENBAO_RESPONSE_PATH = config.toh.capabilities.secrets.files.response;
            TOH_OPENBAO_METADATA_PATH = config.toh.capabilities.secrets.files.metadata;
            TOH_OPENBAO_TOKEN_PATH = config.toh.capabilities.secrets.files.token;
            TOH_OPENBAO_MACHINE_NAME = config.toh.meta.machine.name;
            TOH_OPENBAO_MACHINES_KEY = config.toh.capabilities.secrets.keys.machines;
            TOH_OPENBAO_AGE_KEY = config.toh.capabilities.secrets.keys.age;
            TOH_OPENBAO_MACHINE_PASSWORD_PATH =
              config.sops.secrets."openbao-machine-${config.toh.meta.machine.name}-pass".path;
            TOH_OPENBAO_ADDRESS = selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.secrets.endpoint { };
            TOH_OPENBAO_OFFER_PORT = builtins.toString cfg.secrets.offerPort;
            TOH_OPENBAO_RETRIES = builtins.toJSON cfg.retries;
          };
        };

        ageKeyMounts = [
          config.toh.capabilities.secrets.files.age
          config.toh.capabilities.secrets.files.response
          config.toh.capabilities.secrets.files.metadata
          config.toh.capabilities.secrets.files.token
        ];

        online = [
          "toh-network-online.target"
          "toh-time-synchronized.target"
          "toh-name-service-online.target"
        ];
      in
      {
        options.toh.services = {
          openbao = {
            secrets = {
              enable = lib.mkEnableOption "OpenBao secret management" // {
                default = cfg.enable;
              };

              offerPort = lib.mkOption {
                type = lib.types.port;
                default = 42069;
                description = ''
                  Port on which a machine of the local network offers the age
                  key to a machine that has no token of OpenBao yet.
                '';
              };
            };

            token = {
              enable = lib.mkEnableOption "OpenBao token management" // {
                # NOTE: the init makes a user for every machine of the cluster,
                # so every machine has the password to get a token with
                default = anyMachines;
                defaultText = lib.literalExpression "true when a machine of the cluster runs OpenBao";
              };
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.secrets.enable {
            systemd.services.openbao-age-key-fetch = {
              description = "OpenBao age key fetch";
              path = [ openbaoUsers ];
              script = "openbao-users fetch-age-key";
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              unitConfig = {
                DefaultDependencies = "no";
                RequiresMountsFor = ageKeyMounts;
              };
            };

            systemd.services.openbao-age-key-shred = {
              description = "OpenBao age key shred";
              path = [ openbaoUsers ];
              script = "openbao-users shred-age-key";
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              unitConfig = {
                DefaultDependencies = "no";
                RequiresMountsFor = ageKeyMounts;
              };
            };

            toh.services.openbao.token.enable = true;
          })

          # NOTE: sops needs the age key that the fetch brings, and the shred
          # takes it away once sops installed the secrets with it; the
          # secrets count as initialized between the two, and fail with
          # either
          (lib.mkIf (cfg.secrets.enable && config.toh.meta.cluster.enable) {
            systemd.services.sops-install-secrets = selfLib.systemd.dependsOn [
              "openbao-age-key-fetch.service"
            ];

            systemd.services.openbao-age-key-shred = {
              wantedBy = [ "sops-install-secrets.service" ];
              after = [ "sops-install-secrets.service" ];
            };

            systemd.targets.toh-secrets-initialized = {
              wantedBy = [
                "openbao-age-key-fetch.service"
                "openbao-age-key-shred.service"
              ];
              bindsTo = [
                "openbao-age-key-fetch.service"
                "openbao-age-key-shred.service"
              ];
              after = [
                "openbao-age-key-fetch.service"
              ];
              before = [
                "openbao-age-key-shred.service"
              ];
            };
          })

          (lib.mkIf cfg.token.enable {
            systemd.services.openbao-fetch-token = {
              description = "Fetch a two hour token from OpenBao";
              wantedBy = online;
              after = online;
              path = [ openbaoUsers ];
              script = "openbao-users token ${builtins.toString hours}";
              serviceConfig = {
                Type = "oneshot";
                Restart = "on-failure";
                RestartSec = "10s";
              };
            };

            systemd.timers.openbao-fetch-token = {
              description = "OpenBao token fetch timer for every hour";
              wantedBy = online;
              after = online;
              timerConfig = {
                Unit = "openbao-fetch-token.service";
                OnUnitActiveSec = "${builtins.toString refreshHours}h";
                Persistent = true;
              };
            };

            sops.secrets."openbao-machine-${config.toh.meta.machine.name}-pass" = {
              owner = user;
              group = group;
              mode = selfLib.sops.modes.private;
            };

            cryl.machineSteps."openbao-${config.toh.meta.machine.name}-password" = [
              (selfLib.cryl.fromRun {
                "openbao-machine-${config.toh.meta.machine.name}-pass" =
                  "openbao-machine-${config.toh.meta.machine.name}-pass";
              })
            ];

            # NOTE: a default, because the init makes this key too, on the
            # machine that runs it, and a key that is defined twice there
            # would have different steps from the same key on the others
            cryl.runSteps."openbao-${config.toh.meta.machine.name}-password" = lib.mkDefault (
              lib.mkBefore [
                {
                  step = "key";
                  name = "openbao-machine-${config.toh.meta.machine.name}-pass";
                }
              ]
            );

            toh.services.openbao.createUserGroup = true;
          })
        ];
      };
  };
}
