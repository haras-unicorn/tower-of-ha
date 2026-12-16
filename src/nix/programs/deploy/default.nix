{ selfLib, ... }:

{
  self.nixosModules.programs-deploy = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.programs.deploy;

        user = config.toh.meta.user.user;

        machines = builtins.mapAttrs (_: machine: {
          address = machine.meta.network.ip;
          user = machine.config.toh.meta.user.user;
          inherit (machine.config.toh.programs.deploy) configuration imageVariant;
          ageKeyPath = machine.config.toh.capabilities.secrets.files.age;
        }) config.toh.meta.cluster.machines;

        setPassword = pkgs.harasPackages.writeNushellApplication {
          name = "toh-user-password";
          runtimeInputs = [ pkgs.shadow ];
          text = ''
            let hash = open --raw ${config.toh.meta.sops.secrets."toh-user-pass-hash".path}
            $"${user}:($hash | str trim)\n" | chpasswd --encrypted
          '';
        };
      in
      {
        options.toh.programs.deploy = {
          configuration = lib.mkOption {
            type = lib.types.str;
            default = config.toh.meta.machine.name;
            defaultText = lib.literalExpression "config.toh.meta.machine.name";
            description = ''
              The name of this machine in the `nixosConfigurations` of the
              flake of the deployment, which `toh deploy` and `toh install`
              build.
            '';
          };

          imageVariant = lib.mkOption {
            type = lib.types.str;
            default = "sd-card";
            description = ''
              The variant of `system.build.images` that `toh install` builds
              for this machine.
            '';
          };

          signingKeyName = lib.mkOption {
            type = lib.types.str;
            default = "toh-deploy";
            description = ''
              The name of the key that signs what `toh deploy` copies to a
              machine, which every machine trusts.
            '';
          };

          passwordLength = lib.mkOption {
            type = lib.types.ints.positive;
            default = 32;
            description = ''
              How long the generated password of the user of the cluster is,
              which `toh deploy` hands to sudo.
            '';
          };
        };

        config = lib.mkMerge [
          {
            # NOTE: the image of an SD card is written straight to the card,
            # so it is not compressed
            image.modules.sd-card.sdImage.compressImage = false;

            # NOTE: the public key is made by cryl and reaches the machine
            # through sops, so nix reads it from that file, which it skips
            # while sops has not installed it yet
            nix.extraOptions = ''
              !include ${config.toh.meta.sops.secrets."nix-signing-trust".path}
            '';

            toh.meta.sops.secrets."nix-signing-trust" = {
              public = true;
              restartUnits = [ "nix-daemon.service" ];
            };

            toh.meta.cryl.machine = [
              {
                nix-signing = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/nix-signing-trust";
                        to = "nix-signing-trust";
                      };
                    }
                  ];
                };
              }
            ];

            # NOTE: the format of nix is the name of the key, then the base64
            # of the seed and the public key of ed25519 for the private one,
            # and of the public key alone for the public one; the name is
            # written out, because cryl substitutes variables of the
            # environment, like `$name`, in the script
            toh.meta.cryl.cluster = [
              {
                nix-signing = {
                  generations = [
                    {
                      generator = "script";
                      arguments = {
                        name = "nix-signing-script";
                        text = ''
                          let init = openssl genpkey -algorithm ed25519
                          let seed = $init | openssl pkey -outform DER | tail -c 32
                          let key = $init | openssl pkey -pubout -outform DER | tail -c 32
                          let private = $"${cfg.signingKeyName}:($seed | bytes add --end $key | encode base64)"
                          let public = $"${cfg.signingKeyName}:($key | encode base64)"
                          $private | save -f nix-signing-private
                          $public | save -f nix-signing-public
                          $"extra-trusted-public-keys = ($public)\n" | save -f nix-signing-trust
                        '';
                      };
                    }
                  ];
                };
              }
            ];
          }
          (lib.mkIf config.toh.meta.user.generatedPassword {
            users.users.${user}.extraGroups = [ "wheel" ];

            # NOTE: a service and not `hashedPasswordFile`, because users are
            # made before sops installs its secrets; it runs again on every
            # switch, which resets the password when users are not mutable
            systemd.services.toh-user-password = {
              description = "Set the password of the user of the cluster";
              wantedBy = [
                "multi-user.target"
                "sysinit-reactivation.target"
              ];
              partOf = [ "sysinit-reactivation.target" ];
              requires = [ "toh-secrets-initialized.target" ];
              after = [ "toh-secrets-initialized.target" ];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                ExecStart = lib.getExe setPassword;
              };
            };

            toh.meta.sops.secrets."toh-user-pass" = {
              owner = "root";
              group = "root";
              mode = "0400";
            };

            toh.meta.sops.secrets."toh-user-pass-hash" = {
              owner = "root";
              group = "root";
              mode = "0400";
              restartUnits = [ "toh-user-password.service" ];
            };

            toh.meta.cryl.machine = [
              {
                toh-user-pass = {
                  generations = [
                    {
                      generator = "password-crypt-3";
                      arguments = {
                        private = "toh-user-pass";
                        public = "toh-user-pass-hash";
                        length = cfg.passwordLength;
                      };
                    }
                  ];
                };
              }
            ];
          })
          (lib.mkIf (selfLib.implementing.provided config "shell") {
            toh.programs.cli.parts.deploy = {
              runtimeInputs = [
                config.nix.package
                pkgs.openssh
                pkgs.e2fsprogs
                pkgs.util-linux
                pkgs.findutils
              ];
              textFile = ./cli.nu;
              outputDir = ./output;
              textVariables = {
                TOH_CLI_DEPLOY = builtins.toJSON {
                  inherit (config.toh.meta.source) flake;
                  inherit (config.toh.capabilities.shell) port;
                  inherit machines;
                  keys = {
                    age = config.toh.capabilities.secrets.keys.age;
                    password = "toh-user-pass";
                    signing = "nix-signing-private";
                  };
                };
              };
            };
          })
        ];
      };
  };
}
