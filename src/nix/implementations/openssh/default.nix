{ selfLib, ... }:

{
  self.nixosModules.services-openssh = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.openssh;

        shell = config.toh.capabilities.shell;

        user = config.toh.meta.user.user;
        home = config.toh.meta.user.home;

        machineName = config.toh.meta.machine.name;

        servers = selfLib.cluster.serviceMachines config "openssh";

        # NOTE: every machine that logs in has a key of its own, which every
        # server takes, and the servers log in to each other too
        peers = builtins.filter (
          machine: machine.config.toh.services.openssh.enable || machine.config.toh.capabilities.shell.client
        ) config.toh.meta.cluster.machineList;

        logsIn = cfg.enable || (shell.client && selfLib.implementing.picked config "shell" "openssh");

        variable = machine: suffix: "${lib.toUpper machine.name}_${suffix}";

        knownHost =
          machine:
          let
            ip = machine.meta.network.ip;
            port = machine.config.toh.services.openssh.port;
          in
          if port == 22 then ip else "[${ip}]:${builtins.toString port}";

        mustache =
          {
            name,
            machines,
            suffix,
            key,
            line,
          }:
          {
            generator = "mustache";
            arguments = {
              inherit name;
              listing = {
                type = "map";
                value = builtins.listToAttrs (
                  builtins.map (machine: {
                    name = variable machine suffix;
                    value = "cluster/${machine.name}-${key}";
                  }) machines
                );
              };
              template = builtins.concatStringsSep "\n" (
                builtins.map (machine: line machine "{{${variable machine suffix}}}") machines
              );
              renew = true;
            };
          };

        copy = name: {
          generator = "copy";
          arguments = {
            from = "cluster/${machineName}-${name}";
            to = name;
            renew = true;
          };
        };
      in
      {
        imports = [ (selfLib.implementing.follow "shell" "openssh") ];

        options.toh.services = {
          openssh = {
            enable = lib.mkEnableOption "OpenSSH";

            port = lib.mkOption {
              type = lib.types.port;
              default = 22;
              description = "The port sshd listens on";
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf (selfLib.implementing.provides config "shell" "openssh") {
            toh.capabilities.shell.port = cfg.port;
          })
          (lib.mkIf logsIn {
            programs.ssh.extraConfig = ''
              AddressFamily inet
              IdentityFile %d/.ssh/toh
              UserKnownHostsFile %d/.ssh/known_hosts %d/.ssh/known_hosts2 %d/.ssh/toh_known_hosts
            '';

            # NOTE: otherwise sops leaves .ssh owner root
            systemd.tmpfiles.rules = [
              "d ${home}/.ssh 0700 ${user} ${user} - -"
            ];
            toh.meta.sops.secrets."ssh-known-hosts" = {
              path = "${home}/.ssh/toh_known_hosts";
              owner = user;
              group = user;
              public = true;
            };
            toh.meta.sops.secrets."ssh-public" = {
              path = "${home}/.ssh/toh.pub";
              owner = user;
              group = user;
              public = true;
            };
            toh.meta.sops.secrets."ssh-private" = {
              path = "${home}/.ssh/toh";
              owner = user;
              group = user;
              mode = "0600";
            };

            toh.meta.cryl.machine = [
              {
                openssh = {
                  generations = [
                    (copy "ssh-public")
                    (copy "ssh-private")
                    (mustache {
                      name = "ssh-known-hosts";
                      machines = servers;
                      suffix = "SSH_SERVER_PUBLIC";
                      key = "ssh-server-public";
                      line = machine: key: "${knownHost machine} ${key}";
                    })
                  ];
                };
              }
            ];

            # NOTE: the same on every machine that logs in, so it does not
            # matter which of them cryl reads it from
            toh.meta.cryl.cluster = [
              {
                openssh = {
                  generations =
                    builtins.map (machine: {
                      generator = "ssh-key";
                      arguments = {
                        name = machine.name;
                        public = "${machine.name}-ssh-public";
                        private = "${machine.name}-ssh-private";
                      };
                    }) peers
                    ++ builtins.map (machine: {
                      generator = "ssh-key";
                      arguments = {
                        name = machine.name;
                        public = "${machine.name}-ssh-server-public";
                        private = "${machine.name}-ssh-server-private";
                      };
                    }) servers;
                };
              }
            ];
          })
          (lib.mkIf cfg.enable {
            toh.programs.cli.parts.openssh = {
              runtimeInputs = [ pkgs.openssh ];
              textFile = ./default.nu;
              textVariables = {
                TOH_CLI_SHELL_PORT = builtins.toString shell.port;
              };
            };

            toh.meta.ports.tcp.register.${builtins.toString cfg.port} = "openssh";

            services.openssh.enable = true;
            services.openssh.ports = [ cfg.port ];
            services.openssh.allowSFTP = true;
            services.openssh.settings.PermitRootLogin = "no";
            services.openssh.settings.PasswordAuthentication = false;
            services.openssh.settings.KbdInteractiveAuthentication = false;
            services.openssh.settings.AddressFamily = "inet";
            services.openssh.settings.HostKey = "/etc/ssh/ssh_host_toh";
            # NOTE: the authorized keys and known hosts are secrets of the
            # deployment that cryl makes, so they go into files of their own,
            # the secrets here and above, and not into the options of nixpkgs,
            # which write them into the store when the machine is built
            services.openssh.authorizedKeysFiles = [ "%h/.ssh/toh_authorized_keys" ];

            toh.meta.sops.secrets."ssh-authorized-keys" = {
              path = "${home}/.ssh/toh_authorized_keys";
              owner = user;
              group = user;
              public = true;
            };
            toh.meta.sops.secrets."ssh-server-public" = {
              path = "/etc/ssh/ssh_host_toh.pub";
              owner = "root";
              group = "root";
              public = true;
            };
            toh.meta.sops.secrets."ssh-server-private" = {
              path = "/etc/ssh/ssh_host_toh";
              owner = "root";
              group = "root";
              mode = "0600";
            };

            toh.meta.cryl.machine = [
              {
                openssh-server = {
                  generations = [
                    (copy "ssh-server-public")
                    (copy "ssh-server-private")
                    (mustache {
                      name = "ssh-authorized-keys";
                      machines = peers;
                      suffix = "SSH_PUBLIC";
                      key = "ssh-public";
                      line = _: key: key;
                    })
                  ];
                };
              }
            ];
          })
        ];
      };
  };
}
