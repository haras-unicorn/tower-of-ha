{ selfLib, ... }:

{
  self.nixosModules.services-element = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.element;

        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.element.endpoint;

        # NOTE: nixpkgs merges this into the sample config of Element, which
        # points at matrix.org and the services of Element, so the keys that
        # would reach them are set to null, which Element reads as not set
        element = pkgs.element-web.override {
          conf = {
            default_server_config = {
              "m.homeserver".base_url = config.toh.capabilities.chat.url;
              "m.identity_server" = null;
            };
            disable_custom_urls = true;
            disable_guests = true;
            disable_3pid_login = true;
            integrations_ui_url = null;
            integrations_rest_url = null;
            integrations_widgets_urls = null;
            room_directory.servers = [ ];
            jitsi = null;
            element_call.disable = true;
            mobile_guide_toast = false;
            setting_defaults = {
              "UIFeature.identityServer" = false;
              "UIFeature.voip" = false;
              "UIFeature.widgets" = false;
              "UIFeature.feedback" = false;
            };
          };
        };

        # NOTE: static-web-server 2.44 answers 404 for a symlink that leads out
        # of its root, and the Element above is a folder of symlinks into the
        # Element without the config, with only the config a file of its own,
        # so the root is a copy with every symlink resolved
        elementRoot = pkgs.runCommand "element-root" { } ''
          cp -rL ${element} $out
        '';
      in
      {
        imports = [ (selfLib.implementing.follow "webchat" "element") ];

        options.toh.services = {
          element = {
            enable = lib.mkEnableOption "Element, the web client for the chat";

            port = lib.mkOption {
              type = lib.types.port;
              default = 8093;
              description = "Port of the web server that serves Element.";
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf (selfLib.implementing.provides config "webchat" "element") {
            toh.capabilities.webchat = {
              host = proxyAttrs.host;
              port = proxyAttrs.port;
            };
          })
          (lib.mkIf cfg.enable {
            services.static-web-server = {
              enable = true;
              listen = "${config.toh.meta.network.ip}:${builtins.toString cfg.port}";
              root = elementRoot;
              configuration.general = {
                health = true;
                security-headers = true;
              };
            };

            # NOTE: the socket starts before the network has its address, so it
            # binds to an address the machine does not have yet
            systemd.sockets.static-web-server.socketConfig.FreeBind = true;

            toh.meta.ports.tcp.register.${builtins.toString cfg.port} = "element";

            networking.firewall.allowedTCPPorts = [ cfg.port ];

            toh.meta.backends.element = {
              endpoint.http.port = "element";
              health.endpoint.http = {
                port = "element";
                path = "/health";
              };
            };
          })
        ];
      };
  };
}
