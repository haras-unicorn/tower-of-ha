{ selfLib, ... }:

{
  self.nixosModules.services-garage-users = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.garage;

        runsGarage = cfg.enable;

        initKeyId = name: config.sops.secrets."garage-init-key-${name}-id".path;
        initSecretKey = name: config.sops.secrets."garage-init-key-${name}-secret".path;

        inherit (selfLib.users.ofService config { service = "garage"; }) usersList mergeByUser;
      in
      {
        options.toh.services.garage.users = lib.mkOption {
          default = { };
          description = "Garage S3 users";
          type = lib.types.attrsOf (
            lib.types.submodule (
              selfLib.users.module {
                service = "garage";
                osUsers = config.users.users;
                certs = selfLib.services.garage.certs;
                files = {
                  keyId = {
                    file = selfLib.services.garage.certs.keyId;
                    description = "Path to S3 key id file";
                  };
                  secretKey = {
                    file = selfLib.services.garage.certs.secretKey;
                    description = "Path to S3 secret key file";
                  };
                };
              }
            )
          );
        };

        config = {
          toh.capabilities.s3.logins = lib.mkIf (selfLib.implementing.provides config "s3" "garage") (
            builtins.listToAttrs (
              builtins.map (
                { name, ... }:
                {
                  inherit name;
                  value = {
                    accessKey = "garage-key-${name}-id";
                    secretKey = "garage-key-${name}-secret";
                  };
                }
              ) (builtins.filter ({ generateSecrets, ... }: generateSecrets) usersList)
            )
          );

          sops.secrets = mergeByUser (
            {
              name,
              installSecrets,
              generateSecrets,
              keyId,
              secretKey,
              owner,
              group,
              ...
            }:
            lib.mkMerge [
              (lib.mkIf installSecrets {
                "garage-key-${name}-id" = {
                  inherit owner group;
                  path = keyId;
                  mode = selfLib.sops.modes.private;
                };
                "garage-key-${name}-secret" = {
                  inherit owner group;
                  path = secretKey;
                  mode = selfLib.sops.modes.private;
                };
              })
              (lib.mkIf (generateSecrets && runsGarage) {
                "garage-init-key-${name}-id" = {
                  owner = selfLib.services.garage.user;
                  group = selfLib.services.garage.group;
                  mode = selfLib.sops.modes.private;
                };
                "garage-init-key-${name}-secret" = {
                  owner = selfLib.services.garage.user;
                  group = selfLib.services.garage.group;
                  mode = selfLib.sops.modes.private;
                };
              })
            ]
          );

          cryl.machineSteps = mergeByUser (
            {
              name,
              installSecrets,
              generateSecrets,
              ...
            }:
            let
              initsUser = generateSecrets && runsGarage;
            in
            lib.mkIf (installSecrets || initsUser) {
              "garage-key-${name}" = [
                (selfLib.cryl.fromRun (
                  lib.optionalAttrs installSecrets {
                    "garage-key-${name}-id" = "garage-key-${name}-id";
                    "garage-key-${name}-secret" = "garage-key-${name}-secret";
                  }
                  // lib.optionalAttrs initsUser {
                    "garage-init-key-${name}-id" = "garage-key-${name}-id";
                    "garage-init-key-${name}-secret" = "garage-key-${name}-secret";
                  }
                ))
              ];
            }
          );

          cryl.runSteps = mergeByUser (
            { name, generateSecrets, ... }:
            lib.mkIf generateSecrets {
              "garage-key-${name}" = lib.mkBefore [
                {
                  step = "hex";
                  name = "garage-key-${name}-id-hex";
                  bytes = 12;
                }
                {
                  step = "mustache";
                  name = "garage-key-${name}-id";
                  listing = {
                    type = "map";
                    value.ID = "garage-key-${name}-id-hex";
                  };
                  template = "GK{{{ID}}}";
                }
                {
                  step = "hex";
                  name = "garage-key-${name}-secret";
                  bytes = 32;
                }
              ];
            }
          );

          toh.services.garage.createUserGroup = mergeByUser (
            { installSecrets, ... }: lib.mkIf installSecrets true
          );

          toh.services.garage.init.keys = mergeByUser (
            {
              name,
              generateSecrets,
              ...
            }:
            lib.mkIf (generateSecrets && runsGarage) [
              {
                keyId = initKeyId name;
                secretKey = initSecretKey name;
              }
            ]
          );

          toh.services.garage.init.backupKeyId =
            let
              backupUser = cfg.users.${cfg.backupUser} or null;
            in
            lib.mkIf (runsGarage && backupUser != null && backupUser.generateSecrets) (
              initKeyId cfg.backupUser
            );

          toh.services.garage.init.buckets = mergeByUser (
            {
              name,
              generateSecrets,
              ...
            }:
            lib.mkIf (generateSecrets && runsGarage) [
              {
                bucket = name;
                keyId = initKeyId name;
              }
            ]
          );
        };
      };
  };
}
