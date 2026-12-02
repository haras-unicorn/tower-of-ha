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
                  };
                }
              );
            };

            package = lib.mkOption {
              type = lib.types.package;
              readOnly = true;
              default = selfLib.programs.cli.makePackage pkgs (builtins.attrValues cfg.parts);
              defaultText = lib.literalMD "the CLI made from `toh.programs.cli.parts`";
              description = "The CLI package.";
            };
          };
        };

        config = lib.mkMerge [
          {
            toh.programs.cli.parts.toh = selfLib.programs.cli.parts.toh;
          }
          (lib.mkIf cfg.enable {
            environment.systemPackages = [
              cfg.package
            ];
          })
        ];
      };
  };
}
