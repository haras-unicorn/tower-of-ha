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
      takes.
    */
    makePackage =
      pkgs: parts: defaultEnvironment:
      selfLib.nushell.makeApplicationOfParts pkgs {
        name = "toh";
        inherit parts defaultEnvironment;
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
