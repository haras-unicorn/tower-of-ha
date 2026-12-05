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

        registers = builtins.map (
          machine: machine.config.toh.capabilities.kv.databases.register
        ) config.toh.meta.cluster.machineList;

        clashes = selfLib.registers.clashes registers;

        databases = config.toh.capabilities.kv.databases.at;

        databaseNumber =
          name: database:
          if database == "all" || database == "none" then
            database
          else
            databases.${database}
              or (builtins.throw "The KV database '${database}' of the app '${name}' is not registered in toh.capabilities.kv.databases.");

        inherit
          (selfLib.apps.ofCapability config {
            service = "valkey";
            capability = "kv";
            extend =
              { name, value, ... }:
              {
                kvUser = cfg.users.${name};
                database = databaseNumber name value.database;
              };
          })
          mergeByMachineApps
          mergeAppUsers
          ;
      in
      {
        toh.capabilities.kv.instances = mergeByMachineApps (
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

        toh.capabilities.kv.databases.at = lib.mkIf (selfLib.implementing.provides config "kv" "valkey") (
          lib.mkMerge (builtins.map selfLib.registers.inverse registers)
        );

        assertions = lib.mkIf (selfLib.implementing.provides config "kv" "valkey") [
          {
            assertion = clashes == { };
            message = "Apps of the cluster take the same KV database: ${builtins.toJSON clashes}.";
          }
        ];

        toh.services.valkey.users = mergeAppUsers [
          "group"
          "user"
          "prefix"
          "channels"
          "database"
          "permissions"
        ];
      };
  };
}
