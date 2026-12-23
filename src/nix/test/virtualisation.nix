{ lib, ... }:

{
  self.lib.test.ofKind = kind: machines: {
    nodes = lib.mkIf (kind == "vm") machines;
    containers = lib.mkIf (kind == "container") machines;
  };

  self.lib.test.testModules.virtualisation =
    { lib, ... }:
    {
      options.toh.test = {
        kind = lib.mkOption {
          type = lib.types.enum [
            "container"
            "vm"
          ];
          default = "container";
          description = ''
            Whether the machines of the test are systemd-nspawn containers or
            QEMU VMs. The cluster nodes and the helper servers all follow it.
          '';
        };
      };

      config = {
        nodeDefaults =
          { config, lib, ... }:
          {
            virtualisation.memorySize = 8192; # 8 GiB
            virtualisation.cores = 4;
            virtualisation.graphics = false;

            # NOTE: needed for raft consensus so clock doesn't drift
            # requires VT‑x / AMD‑V enabled in BIOS
            virtualisation.qemu.options = [ "-cpu host,+kvmclock" ];
            boot.kernelParams = lib.mkAfter [
              "clocksource=kvm-clock"
              "tsc=nowatchdog"
            ];

            # NOTE: the vm disk holds the file the ceph OSD keeps its data in,
            # on top of the 1024 MB the disk has by default
            virtualisation.diskSize = lib.mkIf config.toh.services.cephfs.enable (
              1024 + config.toh.services.cephfs.capacityInMB + 16
            );
          };

        containerDefaults =
          { config, lib, ... }:
          {
            # NOTE: ceph-fuse needs /dev/fuse and the VPN services need
            # /dev/net/tun, which the build sandbox only has when the host adds
            # them to extra-sandbox-paths
            virtualisation.systemd-nspawn.options = lib.mkMerge [
              (lib.mkIf (config.toh.services.cephfs.enable || config.toh.capabilities.filesystem.mounts != { }) [
                "--bind=/dev/fuse"
              ])
              (lib.mkIf config.toh.services.easytier.enable [
                "--bind=/dev/net/tun"
              ])
            ];
          };
      };
    };
}
