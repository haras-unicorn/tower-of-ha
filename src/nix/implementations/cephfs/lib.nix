{
  self.lib.implementations.cephfs = {
    capabilities = [ "filesystem" ];
    options = { };
  };

  /**
    The address of the monitor of a machine, with both of its protocols, as
    `mon host` of `ceph.conf` and `monmaptool --addv` take it
  */
  self.lib.services.cephfs.monitorAddress =
    machine:
    let
      ip = machine.meta.network.ip;
      ports = machine.config.toh.services.cephfs.monitorPorts;
    in
    "[v2:${ip}:${builtins.toString ports.v2},v1:${ip}:${builtins.toString ports.v1}]";
}
