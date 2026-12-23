{ selfLib, ... }:

{
  self.lib.programs.cli.parts.time = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.time = ./preview.toml;

  self.nixosModules.capabilities-time = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        servingMachines = builtins.filter (
          machine: machine.config.toh.capabilities.time.enable
        ) config.toh.meta.cluster.machineList;
      in
      {
        # NOTE: ntpdate only asks in its query mode, and sets no clock
        config = lib.mkIf (selfLib.implementing.provided config "time") {
          toh.programs.cli.parts.time = lib.mkMerge [
            selfLib.programs.cli.parts.time
            {
              runtimeInputs = [ pkgs.ntp ];
              textVariables = {
                TOH_CLI_TIME = builtins.toJSON {
                  servers = selfLib.cluster.capabilityAddresses config "time";
                  inherit (config.toh.programs.cli) timeout;
                };
              };
            }
          ];
        };

        options.toh.capabilities.time = {
          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "time");
            default = null;
            description = ''
              The implementation of the time capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };

          enable = lib.mkEnableOption ''
            an NTP server on this machine, on the well-known NTP port, for the
            machines of the network
          '';

          servers = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            readOnly = true;
            default = builtins.map (machine: machine.meta.network.ip) servingMachines;
            defaultText = lib.literalExpression "addresses of the machines that serve time";
            description = ''
              Addresses of the NTP servers of the cluster. A machine that does
              not serve time takes its time from them when there are any.
            '';
          };
        };
      };
  };
}
