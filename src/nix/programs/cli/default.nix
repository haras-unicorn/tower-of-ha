{ selfLib, ... }:

{
  self.nixosModules.programs-cli = {
    flake = true;
    value =
      {
        pkgs,
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.programs.cli;

        sopsPaths = builtins.listToAttrs (
          builtins.map (secret: {
            name = secret.key;
            value = secret.path;
          }) (builtins.attrValues config.toh.meta.sops.secrets)
        );

        defaultEnvironment = {
          TOH_CLI_SOPS = builtins.toJSON sopsPaths;
          TOH_CLI_SECRET_STORE = builtins.toJSON {
            inherit (config.toh.capabilities.secrets.keys) mount cluster machines;
            address =
              if config.toh.meta.proxies ? secrets then
                selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.secrets.endpoint { }
              else
                null;
          };
        }
        // cfg.environment;
      in
      {
        options.toh.programs = {
          cli = {
            enable = lib.mkEnableOption "ToH CLI";

            parts = lib.mkOption {
              default = { };
              description = ''
                Parts of the CLI, joined in the order of their names. Services
                add their commands to the CLI here.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    runtimeInputs = lib.mkOption {
                      type = lib.types.listOf lib.types.package;
                      default = [ ];
                      description = "Packages the commands of the part run.";
                    };

                    text = lib.mkOption {
                      type = lib.types.str;
                      default = "";
                      description = "Nushell text of the part.";
                    };

                    textFile = lib.mkOption {
                      type = lib.types.nullOr lib.types.path;
                      default = null;
                      description = "Nushell file of the part.";
                    };

                    textDir = lib.mkOption {
                      type = lib.types.nullOr lib.types.path;
                      default = null;
                      description = "Directory whose `.nu` files are part of the part.";
                    };

                    textVariables = lib.mkOption {
                      type = lib.types.nullOr (lib.types.attrsOf lib.types.str);
                      default = null;
                      description = "Mustache variables the text of the part is rendered with.";
                    };

                    outputDir = lib.mkOption {
                      type = lib.types.nullOr lib.types.path;
                      default = null;
                      description = ''
                        Directory of the templates of the outputs of the part,
                        one `<tag>.mustache` for every tag it gives
                        `toh-cli output`, which makes Markdown of the record.
                        Only its `.mustache` files count, and not those of
                        its folders, so it is usually the folder of the part.
                      '';
                    };
                  };
                }
              );
            };

            timeout = lib.mkOption {
              type = lib.types.ints.positive;
              default = 5;
              description = ''
                Seconds a command of the CLI waits for a machine or a service
                to answer before it counts it as down, like when it asks every
                machine that serves time.
              '';
            };

            environment = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = { };
              example = {
                TOH_CLI_SECRET_SOURCE = "sops";
              };
              description = ''
                Defaults of the environment of the CLI, which a variable that
                is set already wins over. The tests read the secrets of their
                machine from sops and run as root through it.
              '';
            };

            package = lib.mkOption {
              type = lib.types.package;
              readOnly = true;
              default = selfLib.programs.cli.makePackage pkgs (builtins.attrValues cfg.parts) defaultEnvironment;
              defaultText = lib.literalMD "the CLI made from `toh.programs.cli.parts`";
              description = "The CLI package.";
            };
          };
        };

        config = lib.mkMerge [
          {
            toh.programs.cli.parts = {
              toh = selfLib.programs.cli.parts.toh;

              # NOTE: the programs the core of the CLI runs itself, for its
              # pickers and its secrets
              core.runtimeInputs = [
                pkgs.gum
                pkgs.openbao
              ];
            };
          }
          (lib.mkIf cfg.enable {
            environment.systemPackages = [
              cfg.package
            ];
          })
        ];
      };
  };

  perSystem =
    { lib, pkgs, ... }:
    let
      package = selfLib.programs.cli.makePackage pkgs [ selfLib.programs.cli.parts.toh ] { };

      cliApp = {
        type = "app";
        program = lib.getExe package;
        meta.description = "ToH CLI";
      };
    in
    {
      packages.default = package;

      apps = {
        cli = cliApp;
        default = cliApp;
      };
    };
}
