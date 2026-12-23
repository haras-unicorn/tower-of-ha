{ selfLib, ... }:

{
  self.lib.programs.cli.parts.secrets = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.secrets = ./preview.toml;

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

        fileNextToAgeKey =
          name: description:
          let
            file = selfLib.capabilities.secrets.files.${name};
          in
          {
            type = lib.types.str;
            default = "${builtins.dirOf cfg.files.age}/${file}";
            defaultText = lib.literalMD "`${file}` in the folder of `files.age`";
            inherit description;
          };
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "secrets") {
          toh.programs.cli.parts.secrets = lib.mkMerge [
            selfLib.programs.cli.parts.secrets
            {
              runtimeInputs = [
                pkgs.coreutils
                pkgs.curl
                pkgs.git
                pkgs.openbao
                pkgs.sops
              ];
              textVariables.TOH_CLI_SECRETS_PUBLISH = builtins.toJSON {
                files = {
                  inherit (cfg.checkout) cluster machines;
                };
              };
            }
          ];

          # NOTE: the core of the CLI reads the secrets of every command from
          # the secret store, so this is in its environment and not in the
          # text of the part
          toh.programs.cli.environment.TOH_CLI_SECRET_STORE = builtins.toJSON {
            inherit (cfg.keys) mount cluster machines;
            address =
              if config.toh.meta.proxies ? secrets then
                selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.secrets.endpoint { }
              else
                null;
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
                default = config.sops.age.keyFile;
                defaultText = lib.literalExpression "config.sops.age.keyFile";
                description = ''
                  Where the client of the secret store puts the age key of the
                  machine, for sops, and shreds it after.
                '';
              };
              token = lib.mkOption (fileNextToAgeKey "token" "Secret store token location");
              response = lib.mkOption (fileNextToAgeKey "response" "Secret store token response location");
              metadata = lib.mkOption (fileNextToAgeKey "metadata" "Secret store metadata location");
              root = lib.mkOption (fileNextToAgeKey "root" "Secret store root location");
            };
          };
        };
      };
  };
}
