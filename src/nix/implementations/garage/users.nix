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

        initKeyId = name: config.toh.meta.sops.secrets."garage-init-key-${name}-id".path;
        initSecretKey = name: config.toh.meta.sops.secrets."garage-init-key-${name}-secret".path;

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

          toh.meta.sops.secrets = mergeByUser (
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
                  mode = "0400";
                };
                "garage-key-${name}-secret" = {
                  inherit owner group;
                  path = secretKey;
                  mode = "0400";
                };
              })
              (lib.mkIf (generateSecrets && runsGarage) {
                "garage-init-key-${name}-id" = {
                  owner = selfLib.services.garage.user;
                  group = selfLib.services.garage.group;
                  mode = "0400";
                };
                "garage-init-key-${name}-secret" = {
                  owner = selfLib.services.garage.user;
                  group = selfLib.services.garage.group;
                  mode = "0400";
                };
              })
            ]
          );

          toh.meta.cryl.machine = mergeByUser (
            {
              name,
              installSecrets,
              generateSecrets,
              ...
            }:
            let
              initsUser = generateSecrets && runsGarage;
            in
            lib.mkIf (installSecrets || initsUser) ([
              {
                "garage-key-${name}" = {
                  generations =
                    lib.optionals installSecrets [
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/garage-key-${name}-id";
                          to = "garage-key-${name}-id";
                        };
                      }
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/garage-key-${name}-secret";
                          to = "garage-key-${name}-secret";
                        };
                      }
                    ]
                    ++ lib.optionals initsUser [
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/garage-key-${name}-id";
                          to = "garage-init-key-${name}-id";
                        };
                      }
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/garage-key-${name}-secret";
                          to = "garage-init-key-${name}-secret";
                        };
                      }
                    ];
                };
              }
            ])
          );

          toh.meta.cryl.cluster = mergeByUser (
            { name, generateSecrets, ... }:
            lib.mkIf generateSecrets [
              {
                "garage-key-${name}" = {
                  generations = [
                    {
                      generator = "script";
                      arguments = {
                        name = "garage-key-${name}-id-script";
                        renew = true;
                        text = ''$"GK(openssl rand -hex 12)" | save -f garage-key-${name}-id'';
                      };
                    }
                    {
                      generator = "script";
                      arguments = {
                        name = "garage-key-${name}-secret-script";
                        renew = true;
                        text = ''$"(openssl rand -hex 32)" | save -f garage-key-${name}-secret'';
                      };
                    }
                  ];
                };
              }
            ]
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
