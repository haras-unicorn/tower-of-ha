{
  self,
  selfLib,
  lib,
  ...
}:

{
  self.lib.programs.cli = {
    /**
      The `toh` CLI from its parts, in their order, with the core of its
      commands, the module `toh-cli` in `library/`, and the defaults of its
      environment. A part is what `self.lib.nushell.makeApplicationOfParts`
      takes, and its `outputDir`, when it has one, holds the templates of its
      outputs, one `<tag>.mustache` per tag of `toh-cli output`; the templates
      of the core and of `toh/` are in `output/`.
    */
    makePackage =
      pkgs: parts: defaultEnvironment:
      let
        templates = pkgs.symlinkJoin {
          name = "toh-cli-templates";
          paths = [
            ./output
          ]
          ++ builtins.filter (directory: directory != null) (
            builtins.map (part: part.outputDir or null) parts
          );
        };

        # NOTE: the programs `toh-cli output` runs, which every command may
        # use, so they come with the core and not with a part
        output = {
          runtimeInputs = [
            pkgs.mustache-go
            pkgs.glow
          ];
        };
      in
      selfLib.nushell.makeApplicationOfParts pkgs {
        name = "toh";
        parts = parts ++ [ output ];
        defaultEnvironment = {
          TOH_CLI_TEMPLATES = "${templates}";
        }
        // defaultEnvironment;
        libraries = [ ./library ];
      };

    /**
      The part of the CLI that every machine and the flake package have, with
      the scripts in `toh/`.
    */
    parts.toh = {
      textDir = ./toh;
      textVariables = {
        TOH_CLI_VERSION = lib.trim (builtins.readFile "${self}/VERSION.txt");
      };
    };
  };
}
