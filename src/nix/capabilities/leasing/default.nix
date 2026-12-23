{ selfLib, ... }:

{
  self.lib.programs.cli.parts.leasing = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.leasing = ./preview.toml;

  self.nixosModules.capabilities-leasing = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        # NOTE: an app declares its lease on every machine that may run it,
        # so the machines of an app are the ones that declare it
        declaring = builtins.filter (
          machine: machine.config.toh.capabilities.leasing.apps != { }
        ) config.toh.meta.cluster.machineList;

        apps =
          builtins.zipAttrsWith
            (_: entries: {
              services = (builtins.head entries).services;
              machines = builtins.map (entry: entry.machine) entries;
            })
            (
              builtins.map (
                machine:
                builtins.mapAttrs (_: app: {
                  inherit (app) services;
                  machine = machine.name;
                }) machine.config.toh.capabilities.leasing.apps
              ) declaring
            );

        machines = builtins.listToAttrs (
          builtins.map (machine: {
            inherit (machine) name;
            value = {
              address = machine.meta.network.ip;
              user = machine.config.toh.meta.user.user;
            };
          }) declaring
        );
      in
      {
        # NOTE: which machine holds a lease shows in which one runs its
        # services, which the CLI asks systemd over the shell, the same for
        # every implementation
        config =
          lib.mkIf
            (selfLib.implementing.provided config "leasing" && selfLib.implementing.provided config "shell")
            {
              toh.programs.cli.parts.leasing = lib.mkMerge [
                selfLib.programs.cli.parts.leasing
                {
                  runtimeInputs = [ pkgs.openssh ];
                  textVariables = {
                    TOH_CLI_LEASING = builtins.toJSON {
                      inherit (config.toh.capabilities.shell) port;
                      inherit (config.toh.programs.cli) timeout;
                      inherit apps machines;
                    };
                  };
                }
              ];
            };

        options.toh.capabilities.leasing = {
          enable = lib.mkEnableOption "serving the leasing capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "leasing");
            default = null;
            description = ''
              The implementation of the leasing capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };

          host = lib.mkOption {
            type = lib.types.str;
            description = "The host that the machines with leases ask for them";
          };

          port = lib.mkOption {
            type = lib.types.port;
            description = "The port that the machines with leases ask for them on";
          };

          apps = lib.mkOption {
            default = { };
            description = ''
              Services that may run on only one machine at a time. Every machine
              campaigns for a lock, and the one that holds it runs the services.
              When it stops or loses the lock service, the lock runs out and
              another machine takes over.
            '';
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }:
                {
                  options = {
                    services = lib.mkOption {
                      type = lib.types.listOf lib.types.str;
                      description = ''
                        Systemd services, without `.service`, that run only on the
                        machine holding the lease.
                      '';
                    };

                    key = lib.mkOption {
                      type = lib.types.str;
                      default = "toh/lease/${name}";
                      description = "The key of the lock.";
                    };

                    ttl = lib.mkOption {
                      type = lib.types.ints.positive;
                      default = 10;
                      description = ''
                        Seconds until a lost holder's lock runs out, so also about
                        how long a failover takes.
                      '';
                    };
                  };
                }
              )
            );
          };
        };
      };
  };
}
