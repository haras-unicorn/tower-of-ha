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
      not null. Every attribute of a part may be left out.
    */
    makeApplicationOfParts =
      pkgs:
      {
        name,
        # NOTE: the overlays named the rendered text after the attribute of
        # the package, which is not the name for the CLI, and the tests stay
        # as they were only with the same names
        attr ? name,
        parts,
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
              name = "toh-${attr}-rendered-extra-text";
              inherit text;
              vars = part.textVariables;
            };

        partsText = builtins.foldl' (text: part: text + "\n\n" + partText part) "" parts;
      in
      pkgs.tohPackages.writeNushellApplication {
        inherit name;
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
