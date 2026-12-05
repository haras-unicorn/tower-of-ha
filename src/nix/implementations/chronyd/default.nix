# NOTE: no NTS, because a clock can be so far off that every certificate looks
# invalid to it, and then it could not get the time that would fix it

{ selfLib, ... }:

{
  self.nixosModules.services-chronyd = {
    flake = true;
    value =
      {
        lib,
        pkgs,
        config,
        ...
      }:
      let
        cfg = config.toh.services.chronyd;

        maxCorrection = builtins.toString config.services.chrony.initstepslew.threshold;

        # NOTE: a machine that serves time keeps to its upstream servers, and
        # the others take time from the machines that serve it
        clusterServers = lib.optionals (!cfg.serve) config.toh.capabilities.time.servers;

        subnet = config.toh.meta.network.subnet;

        ntpPort = 123;
      in
      {
        options.toh.services = {
          chronyd = {
            enable = lib.mkEnableOption "Chronyd";

            serve = lib.mkEnableOption "serving time to the network of the cluster";

            externalServers = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [
                "216.239.35.0"
                "216.239.35.4"
                "216.239.35.8"
                "216.239.35.12"
                "162.159.200.1"
                "162.159.200.123"
              ];
              description = ''
                NTP servers outside the cluster, for a machine that serves time
                and for one that finds no machine of the cluster that does. The
                default is the public time of Google and of Cloudflare, as
                addresses, because the clock may be too far off for a lookup of
                a name to work.
              '';
            };
          };
        };

        config = lib.mkIf cfg.enable {
          toh.capabilities.time.enable = cfg.serve;

          services.timesyncd.enable = false;

          networking.timeServers = if clusterServers != [ ] then clusterServers else cfg.externalServers;

          services.chrony = {
            enable = true;
            initstepslew = {
              enabled = true;
              threshold = 1;
            };
            extraConfig = lib.mkIf cfg.serve ''
              allow ${subnet.ip}/${builtins.toString subnet.bits}
            '';
          };

          toh.meta.ports.udp.register = lib.mkIf cfg.serve {
            ${builtins.toString ntpPort} = "chronyd";
          };

          networking.firewall.allowedUDPPorts = lib.mkIf cfg.serve [ ntpPort ];

          systemd.services.chronyd = selfLib.systemd.dependsOn [ "network-online.target" ] // {
            serviceConfig = {
              Restart = lib.mkForce "always";
            };
          };

          systemd.services.chronyd-sync-wait = selfLib.systemd.boundTo [ "chronyd.service" ] // {
            description = "Wait for synchronization from chrony";
            path = [ pkgs.chrony ];
            script = ''
              until chronyc waitsync 1 ${maxCorrection}; do
                chronyc makestep || echo "Could not step the clock, chrony slews it"
                sleep 10
              done
            '';
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              StandardOutput = "journal";
              TimeoutStartSec = "infinity";
              Restart = "on-failure";
            };
          };

          systemd.targets.toh-time-synchronized = {
            bindsTo = [
              "chronyd.service"
              "chronyd-sync-wait.service"
            ];
            wantedBy = [ "chronyd.service" ];
            after = [
              "chronyd.service"
              "chronyd-sync-wait.service"
            ];
          };

          programs.rust-motd.settings = {
            service_status = {
              Chrony = "chronyd";
            };
          };
        };
      };
  };
}
