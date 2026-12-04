{ selfLib, ... }:

{
  self.nixosModules.capabilities-webchat = {
    flake = true;
    value =
      { lib, ... }:
      {
        options.toh.capabilities.webchat = {
          enable = lib.mkEnableOption "serving the webchat capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "webchat");
            default = null;
            description = ''
              The implementation of the webchat capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };
        };
      };
  };
}
