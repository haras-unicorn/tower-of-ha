{ selfLib, ... }:

{
  self.lib.programs.cli.parts.vpn = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.vpn = ./preview.toml;

  self.nixosModules.capabilities-vpn = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      {
        # NOTE: what the vpn gives is that every member reaches every other
        # at its address, so the CLI pings them
        config = lib.mkIf (selfLib.implementing.provided config "vpn") {
          toh.programs.cli.parts.vpn = lib.mkMerge [
            selfLib.programs.cli.parts.vpn
            {
              runtimeInputs = [ pkgs.iputils ];
              textVariables = {
                TOH_CLI_VPN = builtins.toJSON {
                  members = selfLib.cluster.capabilityAddresses config "vpn";
                  inherit (config.toh.programs.cli) timeout;
                };
              };
            }
          ];
        };

        options.toh.capabilities.vpn = {
          enable = lib.mkEnableOption "serving the vpn capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "vpn");
            default = null;
            description = ''
              The implementation of the vpn capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };

        };
      };
  };
}
