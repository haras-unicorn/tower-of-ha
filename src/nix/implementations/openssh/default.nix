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

        user = config.toh.meta.user.user;

        machineName = config.toh.meta.machine.name;

        machines = selfLib.cluster.serviceMachines config "openssh";
      in
      {
        imports = [ (selfLib.implementing.follow "shell" "openssh") ];

        options.toh.services = {
          openssh = {
            enable = lib.mkEnableOption "OpenSSH";
          };
        };

        config = lib.mkIf cfg.enable {
          toh.programs.cli.parts.openssh = {
            runtimeInputs = [ pkgs.openssh ];
            textFile = ./default.nu;
          };

          # NOTE: the ports of sshd are the ones of nixpkgs, which the module
          # does not set
          toh.meta.ports.tcp.register = builtins.listToAttrs (
            builtins.map (port: {
              name = builtins.toString port;
              value = "openssh";
            }) config.services.openssh.ports
          );

          services.openssh.enable = true;
          services.openssh.allowSFTP = true;
          services.openssh.settings.PermitRootLogin = "no";
          services.openssh.settings.PasswordAuthentication = false;
          services.openssh.settings.KbdInteractiveAuthentication = false;
          services.openssh.settings.AddressFamily = "inet";
          services.openssh.settings.HostKey = "/etc/ssh/ssh_host_toh";
          # NOTE: the authorized keys and known hosts are secrets of the
          # deployment that cryl makes, so they go into files of their own,
          # the two secrets below, and not into the options of nixpkgs, which
          # write them into the store when the machine is built
          services.openssh.authorizedKeysFiles = [ "%h/.ssh/toh_authorized_keys" ];

          programs.ssh.extraConfig = ''
            AddressFamily inet
            UserKnownHostsFile %d/.ssh/known_hosts %d/.ssh/known_hosts2 %d/.ssh/toh_known_hosts
          '';

          # NOTE: otherwise sops leaves .ssh owner root
          systemd.tmpfiles.rules = [
            "d ${config.toh.meta.user.home}/.ssh 0700 ${user} ${user} - -"
          ];
          toh.meta.sops.secrets."ssh-authorized-keys" = {
            path = "${config.toh.meta.user.home}/.ssh/toh_authorized_keys";
            owner = user;
            group = user;
            public = true;
          };
          toh.meta.sops.secrets."ssh-known-hosts" = {
            path = "${config.toh.meta.user.home}/.ssh/toh_known_hosts";
            owner = user;
            group = user;
            public = true;
          };
          toh.meta.sops.secrets."ssh-public" = {
            path = "${config.toh.meta.user.home}/.ssh/toh.pub";
            owner = user;
            group = user;
            public = true;
          };
          toh.meta.sops.secrets."ssh-private" = {
            path = "${config.toh.meta.user.home}/.ssh/toh";
            owner = user;
            group = user;
            mode = "0600";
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
              openssh = {
                generations = [
                  {
                    generator = "copy";
                    arguments = {
                      from = "cluster/${machineName}-ssh-public";
                      to = "ssh-public";
                      renew = true;
                    };
                  }
                  {
                    generator = "copy";
                    arguments = {
                      from = "cluster/${machineName}-ssh-private";
                      to = "ssh-private";
                      renew = true;
                    };
                  }
                  {
                    generator = "copy";
                    arguments = {
                      from = "cluster/${machineName}-ssh-server-public";
                      to = "ssh-server-public";
                      renew = true;
                    };
                  }
                  {
                    generator = "copy";
                    arguments = {
                      from = "cluster/${machineName}-ssh-server-private";
                      to = "ssh-server-private";
                      renew = true;
                    };
                  }
                  {
                    generator = "mustache";
                    arguments = {
                      name = "ssh-authorized-keys";
                      listing = {
                        type = "map";
                        value = builtins.listToAttrs (
                          builtins.map (machine: {
                            name = "${lib.toUpper machine.name}_SSH_PUBLIC";
                            value = "cluster/${machine.name}-ssh-public";
                          }) machines
                        );
                      };
                      template = builtins.concatStringsSep "\n" (
                        builtins.map (machine: "{{${lib.toUpper machine.name}_SSH_PUBLIC}}") machines
                      );
                      renew = true;
                    };
                  }
                  {
                    generator = "mustache";
                    arguments = {
                      name = "ssh-known-hosts";
                      listing = {
                        type = "map";
                        value = builtins.listToAttrs (
                          builtins.map (machine: {
                            name = "${lib.toUpper machine.name}_SSH_SERVER_PUBLIC";
                            value = "cluster/${machine.name}-ssh-server-public";
                          }) machines
                        );
                      };
                      template = builtins.concatStringsSep "\n" (
                        lib.flatten (
                          builtins.map (machine: [
                            "${machine.meta.network.ip} {{${lib.toUpper machine.name}_SSH_SERVER_PUBLIC}}"
                          ]) machines
                        )
                      );
                      renew = true;
                    };
                  }
                ];
              };
            }
          ];

          toh.meta.cryl.cluster = [
            {
              openssh = {
                generations = builtins.concatMap (machine: [
                  {
                    generator = "ssh-key";
                    arguments = {
                      name = machine.name;
                      public = "${machine.name}-ssh-public";
                      private = "${machine.name}-ssh-private";
                    };
                  }
                  {
                    generator = "ssh-key";
                    arguments = {
                      name = machine.name;
                      public = "${machine.name}-ssh-server-public";
                      private = "${machine.name}-ssh-server-private";
                    };
                  }
                ]) machines;
              };
            }
          ];
        };
      };
  };
}
