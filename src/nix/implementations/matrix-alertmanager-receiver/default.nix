{ selfLib, ... }:

{
  self.nixosModules.services-matrix-alertmanager-receiver = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.matrix-alertmanager-receiver;

        name = "alertmanager-matrix";
        app = "alerts";

        chat = config.toh.capabilities.chat;
        chatUser = chat.users.${app};

        runtimeDirectory = "/run/${name}";
        configFile = "${runtimeDirectory}/config.json";

        settings = {
          output = configFile;
          url = chat.url;
          user = chatUser.name;
          userId = "@${chatUser.name}:${chat.serverName}";
          password = chatUser.password;
          room = chatUser.room;
          config = {
            http = {
              address = config.toh.meta.network.ip;
              inherit (cfg) port;
              alerts-path-prefix = cfg.alertsPath;
              metrics-path = cfg.metricsPath;
              metrics-enabled = true;
            };
            matrix.homeserver-url = chat.url;
            templating = {
              firing-template = ''
                <p><strong>{{ .Alert.Status | ToUpper }}</strong>
                {{ .Alert.Labels.alertname }} ({{ .Alert.Labels.severity }}):
                {{ .Alert.Annotations.summary }}</p>
              '';
              resolved-template = ''
                <p><strong>RESOLVED</strong> {{ .Alert.Labels.alertname }}:
                {{ .Alert.Annotations.summary }}</p>
              '';
            };
          };
        };

        prepare = pkgs.tohPackages.writeNushellApplication {
          name = "${name}-prepare";
          text = pkgs.harasPackages.renderMustacheText {
            name = "${name}-prepare-text";
            text = builtins.readFile ./default.nu;
            vars = {
              TOH_ALERTMANAGER_MATRIX = builtins.toJSON (settings // { inherit (cfg) roomName; });
            };
          };
        };
      in
      {
        imports = [
          (selfLib.implementing.follow "alerts-chat" "matrix-alertmanager-receiver")
        ];

        options.toh.services.matrix-alertmanager-receiver = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = config.toh.services.alertmanager.enable;
            defaultText = lib.literalExpression "config.toh.services.alertmanager.enable";
            description = ''
              Whether this machine runs the bridge that posts the alerts of
              Alertmanager into the room of the chat app `alerts`.
            '';
          };

          port = lib.mkOption {
            type = lib.types.port;
            default = 9095;
            description = "Port of the bridge that Alertmanager sends the alerts to, behind the proxy.";
          };

          alertsPath = lib.mkOption {
            type = lib.types.str;
            default = "/alerts";
            description = "Path of the bridge that takes the alerts.";
          };

          metricsPath = lib.mkOption {
            type = lib.types.str;
            default = "/metrics";
            description = "Path of the metrics of the bridge, which is also its health check.";
          };

          roomName = lib.mkOption {
            type = lib.types.str;
            default = "toh";
            description = "Name the bridge knows the room by, in the path Alertmanager sends to.";
          };

          invite = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "@me:matrix.example.com" ];
            description = "Chat users invited into the room of the alerts, so that they get them.";
          };

          retrySeconds = lib.mkOption {
            type = lib.types.ints.positive;
            default = 10;
            description = ''
              Seconds between starts of the bridge, which fails until the chat
              has made its user and room. A start logs in only once the room
              is there.
            '';
          };
        };

        config = lib.mkIf cfg.enable {
          users.groups.${name} = { };
          users.users.${name} = {
            isSystemUser = true;
            group = name;
          };

          toh.capabilities.chat.apps.${app} = {
            user = name;
            group = name;
            inherit (cfg) invite;
          };

          systemd.services.${name} = selfLib.systemd.follows [ "toh-network-online.target" ] // {
            description = "Bridge from Alertmanager to the chat";
            unitConfig.StartLimitIntervalSec = 0;
            serviceConfig = {
              User = name;
              Group = name;
              RuntimeDirectory = name;
              RuntimeDirectoryMode = "0700";
              ExecStartPre = lib.getExe prepare;
              ExecStart = "${lib.getExe pkgs.matrix-alertmanager-receiver} --config-path ${configFile}";
              Restart = "always";
              RestartSec = cfg.retrySeconds;
            };
          };

          toh.meta.ports.tcp.register.${builtins.toString cfg.port} = "matrix-alertmanager-receiver";

          networking.firewall.allowedTCPPorts = [ cfg.port ];

          toh.meta.backends.${name} = {
            endpoint.http.port = "matrix-alertmanager-receiver";
            health.endpoint.http = {
              port = "matrix-alertmanager-receiver";
              path = cfg.metricsPath;
            };
          };

          toh.capabilities.metrics.targets.${name} = {
            inherit (cfg) port;
            path = cfg.metricsPath;
          };

          toh.programs.pki.installCa = true;
        };
      };
  };
}
