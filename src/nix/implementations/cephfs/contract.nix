{ selfLib, ... }:

{
  # NOTE: succeeds on a server once CephFS can lose any one server, for the
  # redundant option of the contracts: every monitor is in the quorum again,
  # every placement group is clean again, so all its copies are there, and a
  # metadata server waits to take over; a monitor can take a minute after a
  # split to join, and without it losing one more monitor loses the quorum
  self.lib.test.redundant.cephfs =
    "ceph quorum_status | jq -e '(.quorum | length) == (.monmap.mons | length)' && ceph pg stat | grep -qE '^[0-9]+ pgs: [0-9]+ active[+]clean;' && ceph mds stat | grep -q up:standby";

  # NOTE: seconds CephFS waits on purpose before it takes over, read from the
  # machines of a test, for the failoverDelay option of the faults: the
  # monitors wait out their grace for a silent metadata server, then the new
  # one waits for the mount of the machine that went away
  self.lib.test.failoverDelay.cephfs =
    machines:
    let
      delays = builtins.map (
        machine:
        let
          cephfs = machine.toh.services.cephfs;
        in
        if cephfs.enable then cephfs.monitorDownGrace + cephfs.reconnectTimeout else 0
      ) (builtins.attrValues machines);
    in
    builtins.foldl' (longest: delay: if delay > longest then delay else longest) 0 delays;

  # NOTE: the faults check that the cluster stays correct and not how fast it
  # fails over with the default timings, so a test with faults shortens the
  # graces of CephFS that it waits out on every fault
  self.lib.test.testModules.faults-cephfs =
    { lib, config, ... }:
    let
      cfg = config.toh.test.faults;
    in
    {
      options.toh.test.faults.cephfs = {
        monitorDownGrace = lib.mkOption {
          type = lib.types.ints.positive;
          default = 30;
          description = ''
            The `monitorDownGrace` of CephFS in a test with faults, shorter
            than the default, because every fault of every server waits it
            out once and a test has to fit its budget
          '';
        };

        reconnectTimeout = lib.mkOption {
          type = lib.types.ints.positive;
          default = 20;
          description = ''
            The `reconnectTimeout` of CephFS in a test with faults, shorter
            than the default for the same reason
          '';
        };
      };

      config.defaults = lib.mkIf cfg.enable {
        toh.services.cephfs.monitorDownGrace = lib.mkDefault cfg.cephfs.monitorDownGrace;
        toh.services.cephfs.reconnectTimeout = lib.mkDefault cfg.cephfs.reconnectTimeout;
      };
    };

  self.lib.test.testModules.contracts-filesystem-cephfs = selfLib.test.contract.implementation {
    capability = "filesystem";
    implementation = "cephfs";
    server = {
      toh.capabilities.filesystem.enable = true;
    };
    test =
      { machines, ... }:
      {
        toh.test.contracts.filesystem.redundant = selfLib.test.redundant.cephfs;
        toh.test.faults.failoverDelay = selfLib.test.failoverDelay.cephfs machines;
      };
  };

  self.lib.test.faultTests.contracts-filesystem-cephfs = {
    toh.test.contracts.filesystem = {
      enable = true;
      implementation.cephfs = { };
    };
  };
}
