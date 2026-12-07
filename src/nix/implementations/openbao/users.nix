{ selfLib, ... }:

let
  # NOTE: the age key and the token are both parts of the users, so one
  # application serves the units of both modules
  makeUsers =
    { config, pkgs }:
    selfLib.nushell.makeApplication pkgs {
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
          config.toh.meta.sops.secrets."openbao-machine-${config.toh.meta.machine.name}-pass".path;
        TOH_OPENBAO_ADDRESS = selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.secrets.endpoint { };
        TOH_OPENBAO_OFFER_PORT = builtins.toString config.toh.services.openbao.secrets.offerPort;
        TOH_OPENBAO_RETRIES = builtins.toJSON config.toh.services.openbao.retries;
      };
    };
in
{
  # NOTE: the module names of the old files stay until the fourth pass, so the
  # tests import the modules in the same order (see todo.md)
  self.nixosModules.services-openbao-secrets = {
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

        openbaoUsers = makeUsers { inherit config pkgs; };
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
          };
        };

        config = lib.mkIf cfg.secrets.enable {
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
              RequiresMountsFor = [
                config.toh.capabilities.secrets.files.age
                config.toh.capabilities.secrets.files.response
                config.toh.capabilities.secrets.files.metadata
                config.toh.capabilities.secrets.files.token
              ];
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
              RequiresMountsFor = [
                config.toh.capabilities.secrets.files.age
                config.toh.capabilities.secrets.files.response
                config.toh.capabilities.secrets.files.metadata
                config.toh.capabilities.secrets.files.token
              ];
            };
          };

          toh.services.openbao.token.enable = true;
        };
      };
  };

  self.nixosModules.services-openbao-token = {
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

        openbaoUsers = makeUsers { inherit config pkgs; };
      in
      {
        options.toh.services = {
          openbao = {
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

        config = lib.mkIf cfg.token.enable {
          systemd.services.openbao-fetch-token = {
            description = "Fetch a two hour token from OpenBao";
            wantedBy = [
              "toh-network-online.target"
              "toh-time-synchronized.target"
              "toh-name-service-online.target"
            ];
            after = [
              "toh-network-online.target"
              "toh-time-synchronized.target"
              "toh-name-service-online.target"
            ];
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
            wantedBy = [
              "toh-network-online.target"
              "toh-time-synchronized.target"
              "toh-name-service-online.target"
            ];
            after = [
              "toh-network-online.target"
              "toh-time-synchronized.target"
              "toh-name-service-online.target"
            ];
            timerConfig = {
              Unit = "openbao-fetch-two-hour-token.service";
              OnUnitActiveSec = "${builtins.toString refreshHours}h";
              Persistent = true;
            };
          };

          toh.meta.sops.secrets."openbao-machine-${config.toh.meta.machine.name}-pass" = {
            owner = user;
            group = group;
            mode = "0400";
          };

          toh.meta.cryl.machine = [
            {
              "openbao-${config.toh.meta.machine.name}-password" = {
                generations = [
                  {
                    generator = "copy";
                    arguments = {
                      from = "cluster/openbao-machine-${config.toh.meta.machine.name}-pass";
                      to = "openbao-machine-${config.toh.meta.machine.name}-pass";
                    };
                  }
                ];
              };
            }
          ];

          toh.meta.cryl.cluster = [
            {
              "openbao-${config.toh.meta.machine.name}-password" = {
                generations = [
                  {
                    generator = "key";
                    arguments = {
                      name = "openbao-machine-${config.toh.meta.machine.name}-pass";
                    };
                  }
                ];
              };
            }
          ];

          toh.services.openbao.createUserGroup = true;
        };
      };
  };
}
