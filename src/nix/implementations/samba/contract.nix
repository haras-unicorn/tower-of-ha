{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-share-samba = selfLib.test.contract.implementation {
    capability = "share";
    implementation = "samba";
    server = {
      toh.capabilities.leasing.enable = true;
      toh.capabilities.dns.enable = true;
      toh.capabilities.proxy.enable = true;
      toh.capabilities.filesystem.enable = true;
      toh.capabilities.share.enable = true;
    };
    test =
      { machines, ... }:
      {
        toh.test.contracts.share = {
          # NOTE: Samba has no target of its own and joins the one of the
          # filesystem it shares
          online = "toh-filesystem-online.target";
          redundant = selfLib.test.redundant.cephfs;
        };
        toh.test.faults.failoverDelay = selfLib.test.failoverDelay.cephfs machines;
        # NOTE: smbd logs every failed connection, which would push the
        # filesystem and the lease out of the report
        toh.test.faults.reportUnits = [
          "ceph*"
          "*.mount"
          "toh-lease-samba.service"
        ];
        # NOTE: what every process waits on, and whether every ceph-fuse
        # mount still answers, which the journal does not show; init once
        # hung on a local socket after a split healed, so what it sends to
        # and which local sockets back up are here too
        toh.test.faults.reportCommands = [
          "ps -eo pid,stat,wchan:32,args"
          "cat /proc/1/syscall; ls -l /proc/1/fd"
          "ss -xap | awk 'NR == 1 || $3 > 0'"
          "findmnt --types fuse.ceph-fuse --output TARGET --noheadings | xargs -r -n1 timeout 5 stat --file-system 2>&1"
        ];
      };
  };

  self.lib.test.faultTests.contracts-share-samba = {
    toh.test.contracts.share = {
      enable = true;
      implementation.samba = { };
    };
  };
}
