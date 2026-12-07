{ selfLib, ... }:

{
  self.nixosModules.services-forgejo = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.forgejo;

        httpPort = cfg.httpPort;
        sshPort = cfg.sshPort;

        proxyHttpAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.forgejo.endpoint;
        proxySshAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.git.endpoint;

        forgejoCfg = config.services.forgejo;
        configFile = cfg.config.path;
        exeWithConfig = ''${lib.getExe forgejoCfg.package} --config "${configFile}"'';

        owner = "forgejo";
        group = "forgejo";
      in
      {
        imports = [ (selfLib.implementing.follow "git" "forgejo") ];

        options.toh.services = {
          forgejo = {
            enable = lib.mkEnableOption "Forgejo git service";

            createUserGroup = lib.mkEnableOption "forgejo user and group creation";

            retries = selfLib.nushell.retriesOption;

            httpPort = lib.mkOption {
              type = lib.types.port;
              default = 3000;
              description = ''
                Port of the web interface and the API of Forgejo. The key-value
                databases of Forgejo are numbered from it.
              '';
            };

            sshPort = lib.mkOption {
              type = lib.types.port;
              default = 2222;
              description = "Port of the SSH server of Forgejo.";
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.createUserGroup {
            users.groups.${group} = { };

            users.users.${owner} = {
              home = lib.mkForce "/var/empty";
              useDefaultShell = lib.mkForce false;
              group = group;
              isSystemUser = true;
            };
          })
          (lib.mkIf (selfLib.implementing.provides config "git" "forgejo") {
            toh.capabilities.git = {
              http = {
                host = proxyHttpAttrs.host;
                port = proxyHttpAttrs.port;
              };
              ssh = {
                host = proxySshAttrs.host;
                port = proxySshAttrs.port;
                user = owner;
              };
            };
          })
          (lib.mkIf cfg.enable {
            environment.systemPackages = [
              pkgs.forgejo-cli
              pkgs.forgejo
              pkgs.git
            ];

            services.forgejo = {
              enable = true;
              package = pkgs.forgejo-lts;
              user = owner;
              group = group;

              # NOTE: with the wizard on, nixpkgs makes no config and no
              # secrets of its own; init.nix makes both from the secrets of
              # the cluster, and its INSTALL_LOCK keeps the wizard from showing
              useWizard = true;
            };

            systemd.services.forgejo = {
              preStart = lib.mkForce ''
                ${exeWithConfig} admin regenerate hooks
                if [ -r ${forgejoCfg.stateDir}/.ssh/authorized_keys ]; then
                  ${exeWithConfig} admin regenerate keys
                fi
              '';
              environment = {
                HOME = forgejoCfg.stateDir;
              };
              serviceConfig = {
                ExecStart = lib.mkForce ''
                  ${exeWithConfig} web --pid /run/forgejo/forgejo.pid
                '';
                LoadCredential = lib.mkForce [ ];
              };
            };

            systemd.targets.toh-git-online = {
              wantedBy = [ "forgejo.service" ];
              bindsTo = [ "forgejo.service" ];
              after = [ "forgejo.service" ];
            };

            toh.meta.ports.tcp.register = {
              ${builtins.toString httpPort} = "forgejo-http";
              ${builtins.toString sshPort} = "forgejo-ssh";
            };

            networking.firewall.allowedTCPPorts = [
              httpPort
              sshPort
            ];

            toh.meta.backends.forgejo = {
              endpoint.http = {
                port = "forgejo-http";
              };
              health.endpoint.http = {
                port = "forgejo-http";
                path = "/api/healthz";
              };
            };

            toh.meta.backends.git = {
              endpoint.tcp = {
                port = "forgejo-ssh";
                sslTermination = "passthrough";
              };
              health.endpoint.tcp = {
                port = "forgejo-ssh";
                packets = [
                  {
                    send = null;
                    expect = "SSH";
                  }
                ];
              };
            };

            toh.services.forgejo.createUserGroup = true;
          })
        ];
      };
  };
}
