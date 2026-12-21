{ selfLib, ... }:

let
  # NOTE: the dash is on purpose, systemd names the mount unit of a path
  # with a dash differently from one without
  mountPath = "/mnt/ceph-mount";

  healthCommands = allowedChecks: [
    ''command_node.wait_until_succeeds("systemctl is-active toh-filesystem-online.target", timeout=WAIT_STACK)''
    ''
      import json
      allowed = json.loads('${builtins.toJSON ([ "MON_CLOCK_SKEW" ] ++ allowedChecks)}')

      def healthy(last_try):
        status = json.loads(command_node.succeed("ceph -s --format json"))
        unexpected = [
          check for check in status["health"].get("checks", {})
          if not any(check.startswith(prefix) for prefix in allowed)
        ]
        if last_try:
          assert not unexpected, f"CephFS is suffering from something other than {allowed}: '{status}'"
        return not unexpected

      retry(healthy, timeout_seconds=WAIT_SETTLE)
    ''
  ];

  mountCommands =
    allowedChecks:
    healthCommands allowedChecks
    ++ [
      (
        node:
        let
          name = node.toh.meta.machine.name;
        in
        ''
          command_node.succeed("echo 'Hello from ${name}!' > ${mountPath}/hello-world-${name}")
        ''
      )
      (
        { node, machineList, ... }:
        let
          others = builtins.filter (
            other: other.toh.meta.machine.name != node.toh.meta.machine.name
          ) machineList;
        in
        builtins.concatStringsSep "\n" (
          builtins.map (
            other:
            let
              name = other.toh.meta.machine.name;
            in
            ''command_node.succeed("cat ${mountPath}/hello-world-${name} | grep -q 'Hello from ${name}!'")''
          ) others
        )
      )
    ];
in
{
  self.nixosTests.services-cephfs = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.capabilities.filesystem.enable = true;
      };
    };

    toh.test.commands.perNodeInCluster.node = healthCommands [ ];
  };

  self.nixosTests.services-cephfs-mount = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.capabilities.filesystem.enable = true;
        toh.capabilities.filesystem.mounts.${mountPath} = { };
      };
    };

    toh.test.commands.perNodeInCluster.node = mountCommands [ ];
  };

  # NOTE: kernels before 7.0 refuse the 32 byte keys newer ceph makes, and
  # the test vms run an older kernel, so this test asks for the old 16 byte
  # keys through `keyType`, which the key steps of cryl follow
  self.nixosTests.services-cephfs-kernel-mount = selfLib.test.makeNixosTest {
    toh.test.tier = 3;
    # NOTE: ceph OSDs need disks and the mounts a kernel module
    toh.test.kind = "vm";

    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.capabilities.filesystem.enable = true;
        toh.services.cephfs.mountDriver = "kernel";
        toh.services.cephfs.keyType = "aes";
        toh.capabilities.filesystem.mounts.${mountPath} = { };
      };
    };

    # NOTE: allowing aes keys is what the insecure key checks warn about
    toh.test.commands.perNodeInCluster.node = mountCommands [ "AUTH_INSECURE" ];
  };
}
