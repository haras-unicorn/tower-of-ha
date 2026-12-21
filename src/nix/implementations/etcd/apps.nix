{ selfLib, ... }:

{
  self.nixosModules.services-etcd-apps = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        leases = config.toh.capabilities.leasing.apps;

        etcdUrl = selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.etcd.endpoint { };

        secretsName = "lease-etcd";
        caSecret = "${secretsName}-ca";
        publicSecret = "${secretsName}-public";
        privateSecret = "${secretsName}-private";

        secretPath = name: config.toh.meta.sops.secrets.${name}.path;

        leaseService = name: "toh-lease-${name}";
      in
      {
        config = lib.mkIf (leases != { }) {
          systemd.services = lib.mkMerge (
            lib.mapAttrsToList (name: lease: {
              ${leaseService name} = {
                description = "Hold the '${name}' lease and run its services";
                wantedBy = [ "multi-user.target" ];
                wants = [ "toh-config-online.target" ];
                after = [ "toh-config-online.target" ];
                path = [
                  pkgs.etcd
                  config.systemd.package
                ];
                # NOTE: etcdctl prints the lock key once it holds the lock and
                # then waits until it is stopped or the lock runs out; the trap
                # keeps the shell alive until etcdctl has released the lock and
                # exited, because in containers systemd does not notice when
                # the last process of a unit exits after its main process
                script = ''
                  trap true TERM
                  etcdctl \
                    --endpoints=${etcdUrl} \
                    --cacert=${secretPath caSecret} \
                    --cert=${secretPath publicSecret} \
                    --key=${secretPath privateSecret} \
                    lock --ttl=${builtins.toString lease.ttl} ${lease.key} \
                    | {
                      read -r _
                      systemctl start --no-block ${
                        builtins.concatStringsSep " " (builtins.map (service: "${service}.service") lease.services)
                      }
                      cat >/dev/null
                    }
                '';
                startLimitIntervalSec = 0;
                # NOTE: the release goes through the proxy, which may stop
                # before this service on a shutdown; the lock runs out after
                # its TTL anyway, so a stop waits no longer than that
                serviceConfig = {
                  Restart = "always";
                  RestartSec = lease.ttl;
                  TimeoutStopSec = lease.ttl;
                };
              };
            }) leases
            ++ lib.concatLists (
              lib.mapAttrsToList (
                name: lease:
                builtins.map (service: {
                  ${service} = {
                    wantedBy = lib.mkForce [ ];
                    bindsTo = [ "${leaseService name}.service" ];
                    after = [ "${leaseService name}.service" ];
                  };
                }) lease.services
              ) leases
            )
          );

          toh.meta.sops.secrets = selfLib.programs.pki.sopsSecrets {
            name = secretsName;
            ca = caSecret;
            # NOTE: Go refuses ML-DSA keys with both seed and expanded key
            seedOnly = true;
          };

          cryl.machineSteps.lease = [
            (selfLib.programs.pki.tlsLeaf {
              name = secretsName;
              commonName = "${config.toh.meta.machine.name}-lease";
              sans = [ config.toh.meta.network.ip ];
            })
            (selfLib.programs.pki.seedOnlyKey secretsName)
          ];

          toh.programs.pki.generateCa = true;
        };
      };
  };
}
