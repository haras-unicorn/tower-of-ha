{ selfLib, inputs, ... }:

{
  self.lib.capabilities.secrets = {
    directories = {
      cluster = "$out/cluster";
      machines = "$out/machines";
      external = "$out/external";
    };

    keys = {
      mount = "kv";
      cluster = "toh/cluster";
      machines = "toh/machines";
      external = "toh/external";
      root = "toh/root";
      age = "age-private";
    };

    files = {
      token = "token.txt";
      response = "response.txt";
      metadata = "metadata.json";
      root = "root.json";
    };
  };

  self.nixosModules.capabilities-secrets = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      {
        # NOTE: every deployment has its sops files, OpenBao or not, so the
        # commands that make them are there without the capability
        config.toh.programs.cli.parts.secrets = {
          runtimeInputs = [
            inputs.cryl.packages.${pkgs.stdenv.hostPlatform.system}.cryl
            config.nix.package
            pkgs.git
            pkgs.curl
            pkgs.openbao
          ];
          textFile = ./cli.nu;
          outputDir = ./output;
        };

        options.toh.capabilities = {
          secrets = {
            enable = lib.mkEnableOption "serving the secrets capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "secrets");
              default = null;
              description = ''
                The implementation of the secrets capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            directories = {
              cluster = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.directories.cluster;
                description = "Secrets cluster directory";
              };
              machines = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.directories.machines;
                description = "Secrets machines directory";
              };
              external = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.directories.external;
                description = "Secrets external directory";
              };
            };

            keys = {
              mount = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.keys.mount;
                description = "Secrets mount";
              };
              cluster = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.keys.cluster;
                description = "Secrets cluster key folder";
              };
              machines = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.keys.machines;
                description = "Secrets machines key folder";
              };
              external = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.keys.external;
                description = "Secrets external key folder";
              };
              root = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.keys.root;
                description = "Secrets root key folder";
              };
              age = lib.mkOption {
                type = lib.types.str;
                default = selfLib.capabilities.secrets.keys.age;
                description = "Secrets age key";
              };
            };

            files = {
              age = lib.mkOption {
                type = lib.types.str;
                description = "Age key location";
              };
              sops = lib.mkOption {
                type = lib.types.str;
                description = "Sops file location";
              };
              token = lib.mkOption {
                type = lib.types.str;
                description = "Secret store token location";
              };
              response = lib.mkOption {
                type = lib.types.str;
                description = "Secret store token response location";
              };
              metadata = lib.mkOption {
                type = lib.types.str;
                description = "Secret store metadata location";
              };
              root = lib.mkOption {
                type = lib.types.str;
                description = "Secret store root location";
              };
            };
          };
        };
      };
  };
}
