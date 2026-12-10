{ selfLib, lib, ... }:

let
  readDirText =
    dir:
    builtins.concatStringsSep "\n\n" (
      builtins.map (script: builtins.readFile (lib.path.append dir script)) (
        builtins.filter (lib.hasSuffix ".nu") (builtins.attrNames (builtins.readDir dir))
      )
    );
in
{
  self.lib.nushell = {
    /**
      The shared library of the Nushell scripts, which every application of
      ToH finds on its include path, so a script says `use toh *`.
    */
    library = ../../nu;

    /**
      The option of how the scripts of a service retry a step, which the
      scripts read as the settings of `retry` from the library: how many
      times, how many seconds apart, and how many seconds each try may take.
    */
    retriesOption = lib.mkOption {
      default = { };
      description = ''
        How the scripts of the service retry a step: how many times, how many
        seconds apart, and how many seconds each try may take.
      '';
      type = lib.types.submodule {
        options = {
          attempts = lib.mkOption {
            type = lib.types.ints.positive;
            default = 10;
            description = "How many times a script tries a step.";
          };

          delay = lib.mkOption {
            type = lib.types.ints.positive;
            default = 5;
            description = "Seconds a script waits before it tries a step again.";
          };

          timeout = lib.mkOption {
            type = lib.types.ints.positive;
            default = 30;
            description = "Seconds each try of a step may take.";
          };
        };
      };
    };

    /**
      A Nushell application of ToH from one part, see
      `makeApplicationOfParts` for what a part holds.
    */
    makeApplication =
      pkgs:
      {
        name,
        runtimeInputs ? [ ],
        text ? "",
        textFile ? null,
        textDir ? null,
        textVariables ? null,
      }:
      selfLib.nushell.makeApplicationOfParts pkgs {
        inherit name;
        parts = [
          {
            inherit
              runtimeInputs
              text
              textFile
              textDir
              textVariables
              ;
          }
        ];
      };

    /**
      A Nushell application of ToH, with the commands `toh name` and `toh
      file` and then the text of every part in order. A part has
      runtimeInputs, and its text is text, the file textFile and every `.nu`
      file in textDir, rendered with mustache from textVariables when that is
      not null. Every attribute of a part may be left out. Besides the shared
      library, the scripts find the libraries in libraries, and the
      environment starts from defaultEnvironment where it is not set.
    */
    makeApplicationOfParts =
      pkgs:
      {
        name,
        parts,
        libraries ? [ ],
        defaultEnvironment ? { },
      }:
      let
        partText =
          part:
          let
            text = builtins.concatStringsSep "\n\n" [
              (part.text or "")
              (if (part.textFile or null) == null then "" else builtins.readFile part.textFile)
              (if (part.textDir or null) == null then "" else readDirText part.textDir)
            ];
          in
          if (part.textVariables or null) == null then
            text
          else
            pkgs.harasPackages.renderMustacheText {
              name = "toh-${name}-rendered-extra-text";
              inherit text;
              vars = part.textVariables;
            };

        partsText = builtins.foldl' (text: part: text + "\n\n" + partText part) "" parts;
      in
      pkgs.harasPackages.writeNushellApplication {
        inherit name defaultEnvironment;
        libraries = [ selfLib.nushell.library ] ++ libraries;
        runtimeInputs = [ pkgs.nushell ] ++ builtins.concatMap (part: part.runtimeInputs or [ ]) parts;
        text = ''
          def "toh name" [] {
            "${name}"
          }

          def "toh file" [] {
            $"($env.FILE_PWD)/(toh name)"
          }

          ${partsText}
        '';
      };
  };
}
