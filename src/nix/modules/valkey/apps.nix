{ selfLib, ... }:

{
  self.nixosModules.services-valkey-apps = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.valkey;

        inherit
          (selfLib.apps.ofCapability config {
            service = "valkey";
            capability = "kv";
            extend =
              { name, ... }:
              {
                kvUser = cfg.users.${name};
              };
          })
          mergeByClusterApps
          mergeByMachineApps
          ;
      in
      {
        toh.meta.kv.instances = mergeByMachineApps (
          {
            name,
            kvUser,
            prefix,
            database,
            ...
          }:
          {
            ${name} = {
              user = name;
              password = kvUser.password;
              url = kvUser.url;
              prefix = lib.mkIf (prefix != "all" && prefix != "none") prefix;
              database = lib.mkIf (builtins.isInt database) database;
              ssl = {
                ca = kvUser.ca;
                crt = kvUser.crt;
                key = kvUser.key;
              };
              parameters = {
                ssl = "True";
                ssl_cert_reqs = "required";
                ssl_ca_path = kvUser.ca;
                ssl_certfile = kvUser.crt;
                ssl_keyfile = kvUser.key;
              }
              // lib.optionalAttrs (prefix != "all" && prefix != "none") {
                key_prefix = prefix;
              }
              // lib.optionalAttrs (builtins.isInt database) {
                db = database;
              };
            };
          }
        );

        toh.services.valkey.users = lib.mkMerge [
          (mergeByMachineApps (
            {
              name,
              prefix,
              channels,
              database,
              permissions,
              group,
              user,
              ...
            }:
            {
              ${name} = {
                installSecrets = true;
                inherit
                  group
                  user
                  prefix
                  channels
                  database
                  permissions
                  ;
              };
            }
          ))
          (mergeByClusterApps (
            {
              name,
              prefix,
              channels,
              database,
              permissions,
              group,
              user,
              ...
            }:
            {
              ${name} = {
                generateSecrets = true;
                inherit
                  group
                  user
                  prefix
                  channels
                  database
                  permissions
                  ;
              };
            }
          ))
        ];
      };
  };
}
