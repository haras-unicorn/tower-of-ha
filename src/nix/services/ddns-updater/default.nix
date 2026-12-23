{ selfLib, ... }:

{
  self.nixosModules.services-ddns-updater = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.ddns-updater;

        httpPort = cfg.httpPort;
        healthPort = cfg.healthPort;
      in
      {
        options.toh.services = {
          ddns-updater = {
            enable = lib.mkEnableOption "ddns-updater";

            httpPort = lib.mkOption {
              type = lib.types.port;
              default = 8000;
              description = "Port of the web interface of ddns-updater.";
            };

            healthPort = lib.mkOption {
              type = lib.types.port;
              default = 9999;
              description = "Port of the health server of ddns-updater.";
            };

            period = lib.mkOption {
              type = lib.types.str;
              default = "5m";
              description = "How often ddns-updater looks up the public address";
            };

            cooldown = lib.mkOption {
              type = lib.types.str;
              default = "5m";
              description = "How long ddns-updater waits before it updates a record again";
            };

            duckdns = {
              enable = lib.mkEnableOption "ddns-updater DuckDNS";

              tokenSecret = lib.mkOption {
                type = lib.types.str;
                default = "ddns-updater-duckdns-token";
                description = "DuckDNS token secret";
              };
            };

            cloudflare = {
              enable = lib.mkEnableOption "ddns-updater Cloudflare";

              zoneIdentifierSecret = lib.mkOption {
                type = lib.types.str;
                default = "ddns-updater-cloudflare-zone-identifier";
                description = "Cloudflare zone identifier secret";
              };

              tokenSecret = lib.mkOption {
                type = lib.types.str;
                default = "ddns-updater-cloudflare-token";
                description = "Cloudflare token secret";
              };
            };
          };
        };

        config = lib.mkIf cfg.enable {
          assertions = [
            {
              assertion = config.toh.meta.domains.machineSecret != null;
              message = ''
                ToH ddns-updater requires a domain name for the configured machine.
                Please set the required domain name secret for this machine
                with `toh.meta.domains.machineSecret`.
              '';
            }
          ];

          services.ddns-updater.enable = true;
          services.ddns-updater.environment = {
            CONFIG_FILEPATH = config.sops.secrets."ddns-updater-settings".path;
            LISTENING_ADDRESS = ":${builtins.toString httpPort}";
            HEALTH_SERVER_ADDRESS = ":${builtins.toString healthPort}";
            # NOTE: ddns-updater does not read /etc/resolv.conf and finds no
            # name without this, so it gets the first nameserver of the machine
            RESOLVER_ADDRESS = "${builtins.head config.networking.nameservers}:53";
            PERIOD = cfg.period;
            UPDATE_COOLDOWN_PERIOD = cfg.cooldown;
          };

          users.groups.ddns-updater = { };

          users.users.ddns-updater = {
            group = "ddns-updater";
            isSystemUser = true;
          };

          systemd.services.ddns-updater = {
            serviceConfig = {
              DynamicUser = lib.mkForce false;
              User = lib.mkForce "ddns-updater";
              Group = lib.mkForce "ddns-updater";
              Restart = lib.mkForce "always";
            };
          };

          toh.meta.ports.tcp.register = {
            ${builtins.toString httpPort} = "ddns-updater-http";
            ${builtins.toString healthPort} = "ddns-updater-health";
          };

          networking.firewall.allowedTCPPorts = [
            httpPort
            healthPort
          ];

          toh.meta.backends.ddns-updater = {
            endpoint.http.port = "ddns-updater-http";
          };

          sops.secrets."ddns-updater-settings" = {
            owner = "ddns-updater";
            group = "ddns-updater";
            mode = selfLib.sops.modes.private;
          };

          cryl.machineSteps = lib.mkMerge [
            {
              # NOTE: after the settings of the providers, which it reads
              ddns-updater-settings = lib.mkAfter [
                {
                  step = "mustache";
                  name = "ddns-updater-settings";
                  listing = {
                    type = "map";
                    value =
                      lib.optionalAttrs cfg.duckdns.enable {
                        DDNS_UPDATER_DUCKDNS = "ddns-updater-duckdns";
                      }
                      // lib.optionalAttrs cfg.cloudflare.enable {
                        DDNS_UPDATER_CLOUDFLARE = "ddns-updater-cloudflare";
                      };
                  };
                  template = ''
                    {
                      "settings": [
                        ${builtins.concatStringsSep ", " (
                          lib.optional cfg.duckdns.enable "{{{DDNS_UPDATER_DUCKDNS}}}"
                          ++ lib.optional cfg.cloudflare.enable "{{{DDNS_UPDATER_CLOUDFLARE}}}"
                        )}
                      ]
                    }
                  '';
                }
              ];
            }
            (lib.mkIf cfg.duckdns.enable {
              ddns-updater-duckdns = [
                (selfLib.cryl.fromRun {
                  "ddns-updater-duckdns-domain" = config.toh.meta.domains.machineSecret;
                  "ddns-updater-duckdns-token" = cfg.duckdns.tokenSecret;
                })
                {
                  step = "mustache";
                  name = "ddns-updater-duckdns";
                  listing = {
                    type = "map";
                    value = {
                      DDNS_UPDATER_DUCKDNS_DOMAIN = "ddns-updater-duckdns-domain";
                      DDNS_UPDATER_DUCKDNS_TOKEN = "ddns-updater-duckdns-token";
                    };
                  };
                  template = ''
                    {
                      "provider": "duckdns",
                      "domain": "{{{DDNS_UPDATER_DUCKDNS_DOMAIN}}}",
                      "token": "{{{DDNS_UPDATER_DUCKDNS_TOKEN}}}",
                      "ip_version": "ipv4"
                    }
                  '';
                }
              ];
            })
            (lib.mkIf cfg.cloudflare.enable {
              ddns-updater-cloudflare = [
                (selfLib.cryl.fromRun {
                  "ddns-updater-cloudflare-domain" = config.toh.meta.domains.machineSecret;
                  "ddns-updater-cloudflare-token" = cfg.cloudflare.tokenSecret;
                  "ddns-updater-cloudflare-zone-identifier" = cfg.cloudflare.zoneIdentifierSecret;
                })
                {
                  step = "mustache";
                  name = "ddns-updater-cloudflare";
                  listing = {
                    type = "map";
                    value = {
                      DDNS_UPDATER_CLOUDFLARE_DOMAIN = "ddns-updater-cloudflare-domain";
                      DDNS_UPDATER_CLOUDFLARE_TOKEN = "ddns-updater-cloudflare-token";
                      DDNS_UPDATER_CLOUDFLARE_ZONE_IDENTIFIER = "ddns-updater-cloudflare-zone-identifier";
                    };
                  };
                  template = ''
                    {
                      "provider": "cloudflare",
                      "zone_identifier": "{{{DDNS_UPDATER_CLOUDFLARE_ZONE_IDENTIFIER}}}",
                      "domain": "{{{DDNS_UPDATER_CLOUDFLARE_DOMAIN}}}",
                      "ttl": 1,
                      "token": "{{{DDNS_UPDATER_CLOUDFLARE_TOKEN}}}",
                      "ip_version": "ipv4",
                      "ipv6_suffix": ""
                    }
                  '';
                }
              ];
            })
          ];
        };
      };
  };
}
