{
  self.nixosModules.meta-cluster = {
    flake = true;
    value =
      {
        lib,
        options,
        ...
      }:
      let
        machineSubmodule =
          { lib, ... }:
          {
            options = options.toh.meta.machine // {
              meta = options.toh.meta;
              config = lib.mkOption {
                type = lib.types.raw;
                description = ''
                  Machine NixOS configuration.
                '';
              };
            };
          };
      in
      {
        options.toh.meta = {
          cluster = {
            enable = lib.mkEnableOption ''
              what every machine of a ToH cluster has, the modules of
              `src/nix/cluster/`, like the commands of the CLI that make the
              secrets of the deployment
            '';

            machines = lib.mkOption {
              type = lib.types.attrsOf (lib.types.submodule machineSubmodule);
              default = { };
              description = ''
                Cluster machine attrset.
              '';
            };
            machineList = lib.mkOption {
              type = lib.types.listOf (lib.types.submodule machineSubmodule);
              default = [ ];
              description = ''
                Cluster machine list.
              '';
            };
          };
        };
      };
  };
}
