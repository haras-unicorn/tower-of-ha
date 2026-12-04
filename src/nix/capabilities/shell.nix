{ selfLib, ... }:

{
  self.nixosModules.capabilities-shell = {
    flake = true;
    value =
      { lib, ... }:
      {
        options.toh.capabilities.shell = {
          enable = lib.mkEnableOption "serving the shell capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "shell");
            default = null;
            description = ''
              The implementation of the shell capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };
        };
      };
  };
}
