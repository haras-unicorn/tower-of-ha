{ selfLib, ... }:

{
  self.nixosModules.services-alertmanager = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.alertmanager;

        ip = config.toh.meta.network.ip;

        # NOTE: the nixpkgs module joins the other managers on this port and
        # has no option for it
        clusterPort = cfg.clusterPort;

        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.alertmanager.endpoint;

        receiverCfg = config.toh.services.matrix-alertmanager-receiver;
        receiverAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.alertmanager-matrix.endpoint;

        receiver =
          if receiverCfg.enable then
            {
              name = "matrix";
              webhook_configs = [
                {
                  url = "https://${receiverAttrs.host}:${builtins.toString receiverAttrs.port}${receiverCfg.alertsPath}/${receiverCfg.roomName}";
                  send_resolved = true;
                }
              ];
            }
          else
            { name = "nobody"; };
      in
      {
        imports = [ (selfLib.implementing.follow "alerts" "alertmanager") ];

        options.toh.services.alertmanager = {
          enable = lib.mkEnableOption "Alertmanager, which sends each alert of the cluster once";

          port = lib.mkOption {
            type = lib.types.port;
            default = 9093;
            description = "Port of the API and UI of Alertmanager.";
          };

          clusterPort = lib.mkOption {
            type = lib.types.port;
            default = 9094;
            description = "Port, on TCP and UDP, on which the managers of the cluster talk to each other.";
          };

          groupWait = lib.mkOption {
            type = lib.types.str;
            default = "30s";
            description = "How long the first alert of a group waits for others to send them together.";
          };

          groupInterval = lib.mkOption {
            type = lib.types.str;
            default = "5m";
            description = "How long a group waits before it sends alerts that joined it.";
          };

          repeatInterval = lib.mkOption {
            type = lib.types.str;
            default = "4h";
            description = "How long before an alert that still fires is sent again.";
          };
        };

        config = lib.mkMerge [
          (lib.mkIf (selfLib.implementing.provides config "alerts" "alertmanager") {
            toh.capabilities.alerts = {
              host = proxyAttrs.host;
              port = proxyAttrs.port;
              managers = builtins.map (
                machine:
                "${machine.meta.network.ip}:${builtins.toString machine.config.toh.services.alertmanager.port}"
              ) (selfLib.cluster.serviceMachines config "alertmanager");
            };
          })
          (lib.mkIf cfg.enable {
            services.prometheus.alertmanager = {
              enable = true;
              listenAddress = ip;
              inherit (cfg) port;
              clusterPeers = builtins.map (machine: machine.meta.network.ip) (
                selfLib.cluster.otherServiceMachines config "alertmanager"
              );
              extraFlags = [ "--cluster.listen-address=${ip}:${builtins.toString clusterPort}" ];
              configuration = {
                route = {
                  receiver = receiver.name;
                  group_by = [ "alertname" ];
                  group_wait = cfg.groupWait;
                  group_interval = cfg.groupInterval;
                  repeat_interval = cfg.repeatInterval;
                };
                receivers = [ receiver ];
              };
            };

            systemd.services.alertmanager = selfLib.systemd.follows [ "toh-network-online.target" ];

            toh.meta.ports.tcp.register.${builtins.toString cfg.port} = "alertmanager";
            toh.meta.ports.tcp.register.${builtins.toString clusterPort} = "alertmanager-cluster";
            toh.meta.ports.udp.register.${builtins.toString clusterPort} = "alertmanager-cluster";

            networking.firewall = {
              allowedTCPPorts = [
                cfg.port
                clusterPort
              ];
              allowedUDPPorts = [ clusterPort ];
            };

            toh.meta.backends.alertmanager = {
              endpoint.http.port = "alertmanager";
              health.endpoint.http = {
                port = "alertmanager";
                path = "/-/healthy";
              };
            };

            toh.capabilities.metrics.targets.alertmanager.port = cfg.port;

            toh.programs.pki.installCa = true;
          })
        ];
      };
  };
}
