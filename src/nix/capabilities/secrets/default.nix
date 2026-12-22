{ selfLib, inputs, ... }:

{
  self.lib.capabilities.secrets = {
    keys = {
      mount = "kv";
      cluster = "toh/cluster";
      machines = "toh/machines";
      external = "toh/external";
      root = "toh/root";
      age = "age-private";
    };

    checkout = {
      folder = "secrets";
      cluster = "cluster.yaml";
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
      let
        cfg = config.toh.capabilities.secrets;

        checkoutDefaults = selfLib.capabilities.secrets.checkout;
      in
      {
        config.toh.programs.cli.parts = {
          # NOTE: every deployment has its sops files, with the capability or
          # not, so the commands that make them are there without it
          secrets = {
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

          secrets-publish = lib.mkIf (selfLib.implementing.provided config "secrets") {
            runtimeInputs = [
              pkgs.coreutils
              pkgs.git
              pkgs.openbao
              pkgs.sops
            ];
            textFile = ./publish/cli.nu;
            outputDir = ./publish/output;
            textVariables.TOH_CLI_SECRETS_PUBLISH = builtins.toJSON {
              files = {
                inherit (cfg.checkout) cluster machines;
              };
            };
          };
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

            checkout = {
              cluster = lib.mkOption {
                type = lib.types.str;
                default = "${checkoutDefaults.folder}/${checkoutDefaults.cluster}";
                description = ''
                  The sops file of the secrets of the cluster, relative to the
                  checkout of the repository of the deployment, which
                  `toh secrets publish` copies into the secret store.
                '';
              };

              machines = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = builtins.listToAttrs (
                  builtins.map (machine: {
                    name = machine.name;
                    value = "${checkoutDefaults.folder}/${machine.name}.yaml";
                  }) config.toh.meta.cluster.machineList
                );
                defaultText = lib.literalExpression ''
                  { <machine> = "${checkoutDefaults.folder}/<machine>.yaml"; }
                '';
                description = ''
                  The sops file of every machine of the cluster, by its name,
                  relative to the checkout of the repository of the
                  deployment, which `toh secrets publish` copies into the
                  secret store. The machines that are not here lose their
                  secrets in the secret store when it runs.
                '';
              };
            };

            files = {
              age = lib.mkOption {
                type = lib.types.str;
                description = "Age key location";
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
