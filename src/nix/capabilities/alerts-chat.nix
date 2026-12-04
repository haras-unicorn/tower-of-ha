{ selfLib, ... }:

{
  self.nixosModules.capabilities-alerts-chat = {
    flake = true;
    value =
      { lib, ... }:
      {
        options.toh.capabilities.alerts-chat = {
          enable = lib.mkEnableOption "serving the alerts-chat capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "alerts-chat");
            default = null;
            description = ''
              The implementation of the alerts-chat capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };
        };
      };
  };
}
