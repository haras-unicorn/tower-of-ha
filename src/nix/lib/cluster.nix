{ selfLib, ... }:

{
  self.lib.cluster = {
    serviceMachines =
      config: service:
      builtins.filter (
        machine: machine.config.toh.services.${service}.enable
      ) config.toh.meta.cluster.machineList;

    otherServiceMachines =
      config: service:
      builtins.filter (machine: machine.meta.network.ip != config.toh.meta.network.ip) (
        selfLib.cluster.serviceMachines config service
      );

    anyServiceMachines =
      config: service:
      builtins.any (
        machine: machine.config.toh.services.${service}.enable
      ) config.toh.meta.cluster.machineList;

    /**
      The addresses of the machines that serve a capability, by the names of
      the machines, like for the commands of the CLI that ask every one of
      them.
    */
    capabilityAddresses =
      config: capability:
      builtins.listToAttrs (
        builtins.map
          (machine: {
            inherit (machine) name;
            value = machine.meta.network.ip;
          })
          (
            builtins.filter (
              machine: machine.config.toh.capabilities.${capability}.enable
            ) config.toh.meta.cluster.machineList
          )
      );

    fromTestNodes =
      nodes:
      let
        machines = builtins.mapAttrs (
          _: node:
          node.toh.meta.machine
          // {
            meta = node.toh.meta;
            config = node;
          }
        ) nodes;
      in
      {
        inherit machines;
        machineList = builtins.attrValues machines;
      };
  };

  self.unitTests.cluster = {
    test-capability-addresses = {
      expr = selfLib.cluster.capabilityAddresses {
        toh.meta.cluster.machineList = [
          {
            name = "ash";
            meta.network.ip = "10.0.0.1";
            config.toh.capabilities.time.enable = true;
          }
          {
            name = "birch";
            meta.network.ip = "10.0.0.2";
            config.toh.capabilities.time.enable = false;
          }
        ];
      } "time";
      expected = {
        ash = "10.0.0.1";
      };
    };
  };
}
