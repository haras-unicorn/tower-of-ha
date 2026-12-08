# NOTE: no NTS, because a clock can be so far off that every certificate looks
# invalid to it, and then it could not get the time that would fix it

{ selfLib, ... }:

{
  self.nixosModules.services-chrony-client = {
    flake = true;
    value =
      {
        lib,
        pkgs,
        config,
        ...
      }:
      let
        cfg = config.toh.services.chrony-client;

        time = config.toh.capabilities.time;

        maxCorrection = builtins.toString config.services.chrony.initstepslew.threshold;

        # NOTE: a machine that serves time keeps to the servers outside the
        # cluster, and the others take time from the machines that serve it
        clusterServers = lib.optionals (!time.enable) time.servers;
      in
      {
        options.toh.services = {
          chrony-client = {
            enable = lib.mkEnableOption ''
              keeping the clock of this machine with Chrony, from the machines
              that serve the time capability
            '';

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
          services.timesyncd.enable = false;

          networking.timeServers = if clusterServers != [ ] then clusterServers else cfg.externalServers;

          services.chrony = {
            enable = true;
            initstepslew = {
              enabled = true;
              threshold = 1;
            };
          };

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
