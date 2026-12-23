{ selfLib, ... }:

{
  self.lib.programs.cli.parts.oidc = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.oidc = ./preview.toml;

  self.nixosModules.capabilities-oidc = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        clients = builtins.zipAttrsWith (_: builtins.head) (
          builtins.map (
            machine: builtins.mapAttrs (_: app: app.redirectUris) machine.config.toh.capabilities.oidc.apps
          ) config.toh.meta.cluster.machineList
        );
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "oidc") {
          toh.programs.cli.parts.oidc = lib.mkMerge [
            selfLib.programs.cli.parts.oidc
            {
              runtimeInputs = [ pkgs.curl ];
              textVariables = {
                TOH_CLI_OIDC = builtins.toJSON {
                  inherit (config.toh.capabilities.oidc) issuer;
                  inherit clients;
                  authority = selfLib.programs.pki.authority;
                };
              };
            }
          ];
        };

        options.toh.capabilities = {
          oidc = {
            enable = lib.mkEnableOption "serving the oidc capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "oidc");
              default = null;
              description = ''
                The implementation of the oidc capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            issuer = lib.mkOption {
              type = lib.types.str;
              description = "OIDC issuer URL";
            };
            baseUrl = lib.mkOption {
              type = lib.types.str;
              description = "OIDC provider base URL";
            };
            apps = lib.mkOption {
              default = { };
              description = "OIDC client app registration";
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, ... }:
                  {
                    options = {
                      user = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "OIDC client secret owner linux user";
                      };
                      group = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "OIDC client secret owner linux group";
                      };
                      redirectUris = lib.mkOption {
                        type = lib.types.listOf lib.types.str;
                        default = [ ];
                        description = "OIDC client redirect URIs";
                      };
                      pkce = lib.mkOption {
                        type = lib.types.bool;
                        default = false;
                        description = "OIDC client PKCE";
                      };
                    };
                  }
                )
              );
            };
            clients = lib.mkOption {
              default = { };
              description = "OIDC client credentials for consumers";
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    clientId = lib.mkOption {
                      type = lib.types.str;
                      description = "OIDC client ID";
                    };
                    clientSecret = lib.mkOption {
                      type = lib.types.str;
                      description = "OIDC client secret file path";
                    };
                    issuerUrl = lib.mkOption {
                      type = lib.types.str;
                      description = "OIDC issuer URL";
                    };
                    redirectUris = lib.mkOption {
                      type = lib.types.listOf lib.types.str;
                      default = [ ];
                      description = "OIDC client redirect URIs";
                    };
                  };
                }
              );
            };
          };
        };
      };
  };
}
