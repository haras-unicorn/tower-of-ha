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
      outputs, one `<tag>.mustache` per tag of `toh-cli output`, next to its
      other files; the templates of the core are in the folder of this file,
      the `outputDir` of the `toh` part, which every CLI has.
    */
    makePackage =
      pkgs: parts: defaultEnvironment:
      let
        templatesIn =
          directory:
          builtins.path {
            name = "toh-cli-templates";
            path = directory;
            filter = path: type: type == "regular" && lib.hasSuffix ".mustache" path;
          };

        templates = pkgs.symlinkJoin {
          name = "toh-cli-templates";
          paths = builtins.map templatesIn (
            builtins.filter (directory: directory != null) (builtins.map (part: part.outputDir or null) parts)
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
      The parts of the CLI by name, which every owner of commands of the CLI
      registers here next to its `cli.nu`, with what needs no `pkgs` and no
      `config`: its `textFile` and its `outputDir`. Its module merges this,
      with `lib.mkMerge`, into `toh.programs.cli.parts.<name>` with its
      `runtimeInputs` and `textVariables`, and `dev preview` puts the CLI
      together from all of them, with the fakes of each in `previews.<name>`.

      The part of the CLI that every machine and the flake package have: its
      help, its version and the modes that run another command, like
      `toh json`, and the templates of the core.
    */
    parts.toh = {
      textFile = ./cli.nu;
      outputDir = ./.;
      textVariables = {
        TOH_CLI_VERSION = lib.trim (builtins.readFile "${self}/VERSION.txt");
      };
    };
  };
}
