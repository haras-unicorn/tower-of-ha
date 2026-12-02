{
  self,
  selfLib,
  lib,
  ...
}:

{
  self.lib.programs.cli = {
    /**
      The `toh` CLI from its parts, in their order. A part is what
      `self.lib.nushell.makeApplicationOfParts` takes.
    */
    makePackage =
      pkgs: parts:
      selfLib.nushell.makeApplicationOfParts pkgs {
        name = "toh";
        attr = "cli";
        # NOTE: the overlays of the CLI started with a part that had nothing
        # in it, and the tests stay as they were only with its empty lines
        parts = [ { } ] ++ parts;
      };

    /**
      The part of the CLI that every machine and the flake package have, with
      the scripts in `toh/`.
    */
    parts.toh = {
      textDir = ./toh;
      textVariables = {
        TOH_VERSION = lib.trim (builtins.readFile "${self}/VERSION.txt");
      };
    };
  };
}
