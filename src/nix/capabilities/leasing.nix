{ selfLib, ... }:

{
  self.nixosModules.capabilities-leasing = {
    flake = true;
    value =
      { lib, ... }:
      {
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
