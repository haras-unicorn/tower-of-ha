{ selfLib, ... }:

{
  perSystem =
    { lib, pkgs, ... }:
    let
      package = selfLib.programs.cli.makePackage pkgs [ selfLib.programs.cli.parts.toh ];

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
