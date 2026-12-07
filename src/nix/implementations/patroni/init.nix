{ selfLib, ... }:

{
  self.nixosModules.services-patroni-init = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.patroni;

        patroniInit = selfLib.nushell.makeApplication pkgs {
          name = "patroni-init";
          runtimeInputs = [
            config.services.patroni.postgresqlPackage
            pkgs.patroni
          ];
          textFile = ./init.nu;
          textVariables =
            let
              serializeScripts =
                {
                  files,
                  scripts,
                  extension,
                }:
                let
                  fileList = selfLib.lists.concatMapUniqueAttrValues (
                    { name, value }:
                    {
                      inherit name;
                      path = value;
                    }
                  ) files;
                  scriptList = selfLib.lists.concatMapUniqueAttrValues (
                    { name, value }:
                    {
                      inherit name;
                      path = pkgs.writeText "${name}.${extension}" value;
                    }
                  ) scripts;
                in
                fileList ++ scriptList;

              sqlScripts = serializeScripts (cfg.init.sql // { extension = "sql"; });
              nushellScripts = serializeScripts (cfg.init.nushell // { extension = "nu"; });

              systemdUnits = selfLib.lists.concatMapUniqueAttrValues (
                { name, value }:
                {
                  inherit name;
                  unit = value;
                }
              ) cfg.init.systemd.units;

              initPasswordSql = builtins.concatStringsSep "\n" (
                lib.mapAttrsToList (
                  _: name:
                  let
                    passwordFile = cfg.users.${name}.password;
                  in
                  ''alter user ${name} with password '(open --raw "${passwordFile}")';''
                ) selfLib.services.patroni.superusers
              );
            in
            {
              TOH_DATABASE_INIT_HASH = cfg.init.hash;
              TOH_DATABASE_INIT_COMMAND = ''
                with-env {
                  PGPASSWORD: null
                } {
                  psql -c $"
                    ${selfLib.strings.indentTail "    " initPasswordSql}
                  "
                }
              '';
              TOH_DATABASE_INIT_DATABASE_ENV_FILE =
                cfg.users.${selfLib.services.patroni.superusers.superuser}.env;
              TOH_DATABASE_INIT_SQL_SCRIPTS = builtins.toJSON sqlScripts;
              TOH_DATABASE_INIT_NUSHELL_SCRIPTS = builtins.toJSON nushellScripts;
              TOH_DATABASE_INIT_SYSTEMD_UNITS = builtins.toJSON systemdUnits;
              TOH_DATABASE_INIT_RETRIES = builtins.toJSON cfg.retries;
              TOH_DATABASE_INIT_SCRIPT_TIMEOUT = builtins.toString cfg.init.scriptTimeout;
              TOH_DATABASE_INIT_WAIT_TIMEOUT = builtins.toString cfg.init.waitTimeout;
            };
        };
      in
      {
        options.toh.services = {
          patroni = {
            init = {
              enable = lib.mkEnableOption "Patroni cluster initialization" // {
                default = cfg.enable;
              };

              hash = lib.mkOption {
                type = lib.types.str;
                default = config.toh.meta.source.hash;
                description = "Current initialization hash";
              };

              scriptTimeout = lib.mkOption {
                type = lib.types.ints.positive;
                default = 600;
                description = ''
                  Seconds each try of a script, unit or query of the init of
                  the apps may take.
                '';
              };

              waitTimeout = lib.mkOption {
                type = lib.types.ints.positive;
                default = 3600;
                description = ''
                  Seconds a machine waits for another one to finish the init of
                  the apps before it fails.
                '';
              };

              packages = lib.mkOption {
                type = lib.types.listOf lib.types.package;
                default = [ ];
                description = "Packages to include in the init script";
              };

              sql = {
                scripts = lib.mkOption {
                  type = lib.types.listOf (lib.types.attrsOf lib.types.str);
                  default = [ ];
                  description = "List of SQL scripts (as strings) to execute during initialization";
                };

                files = lib.mkOption {
                  type = lib.types.listOf (lib.types.attrsOf lib.types.path);
                  default = [ ];
                  description = "List of SQL file paths to execute during initialization";
                };
              };

              nushell = {
                scripts = lib.mkOption {
                  type = lib.types.listOf (lib.types.attrsOf lib.types.str);
                  default = [ ];
                  description = "List of nushell scripts (as strings) to execute during initialization (init node only)";
                };

                files = lib.mkOption {
                  type = lib.types.listOf (lib.types.attrsOf lib.types.path);
                  default = [ ];
                  description = "List of nushell script file paths to execute during initialization (init node only)";
                };
              };

              systemd = {
                units = lib.mkOption {
                  type = lib.types.listOf (lib.types.attrsOf lib.types.str);
                  default = [ ];
                  description = "List of systemd units to execute during initialization (init node only)";
                };
              };
            };
          };
        };

        config = lib.mkIf cfg.init.enable {
          # NOTE: as root, because it starts the units that apps name for the
          # init of their database
          systemd.services.patroni-initialization = {
            description = "patroni Initialization";
            wantedBy = [ "patroni.service" ];
            bindsTo = [ "patroni.service" ];
            after = [ "patroni.service" ];
            path = [ patroniInit ];
            script = "patroni-init";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              StandardOutput = "journal";
              TimeoutStartSec = "infinity";
              Restart = "on-failure";
            };
          };

          systemd.targets.toh-database-online = {
            bindsTo = [ "patroni-initialization.service" ];
            after = [ "patroni-initialization.service" ];
          };

          toh.services.patroni.users.${selfLib.services.patroni.superusers.superuser}.installSecrets = true;
        };
      };
  };
}
