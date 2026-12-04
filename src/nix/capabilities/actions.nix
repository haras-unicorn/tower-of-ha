{ selfLib, ... }:

{
  self.nixosModules.capabilities-actions = {
    flake = true;
    value =
      { lib, ... }:
      {
        options.toh.capabilities.actions = {
          enable = lib.mkEnableOption "serving the actions capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "actions");
            default = null;
            description = ''
              The implementation of the actions capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };
        };
      };
  };
}
