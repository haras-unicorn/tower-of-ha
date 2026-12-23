{
  # NOTE: what a machine of a cluster takes from its description in
  # `toh.meta.machine`, as defaults that a deployment may override
  self.nixosModules.cluster-machine = {
    flake = true;
    value =
      { lib, config, ... }:
      {
        config = lib.mkIf config.toh.meta.cluster.enable {
          networking.hostName = lib.mkDefault config.toh.meta.machine.name;
          system.stateVersion = lib.mkDefault config.toh.meta.machine.version;
        };
      };
  };
}
