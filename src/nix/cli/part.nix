{ self, lib, ... }:

{
  self.lib.programs.cli.parts.toh = {
    textDir = ./.;
    textVariables = {
      TOH_VERSION = lib.trim (builtins.readFile "${self}/VERSION.txt");
    };
  };
}
