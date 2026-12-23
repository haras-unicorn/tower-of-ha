{ selfLib, ... }:

{
  # NOTE: tests are not flake checks, because `nix flake check` evaluates all
  # of them in one process, which takes tens of GB; `dev test` runs them one
  # process each
  self.lib.test.makeNixosTest = module: {
    value = _: {
      imports = [ module ] ++ (builtins.attrValues selfLib.test.testModules);
    };
  };

  /**
    The implementation that the tests pick for each capability.
  */
  self.lib.test.implementations = {
    actions = "forgejo-runner";
    alerts = "alertmanager";
    alerts-chat = "matrix-alertmanager-receiver";
    chat = "synapse";
    database = "patroni";
    dns = "coredns";
    email = "maddy";
    filesystem = "cephfs";
    git = "forgejo";
    kv = "valkey";
    ldap = "lldap";
    leasing = "etcd";
    metrics = "prometheus";
    oidc = "authelia";
    proxy = "envoy";
    s3 = "garage";
    secrets = "openbao";
    shell = "openssh";
    share = "samba";
    time = "chronyd";
    vpn = "easytier";
    webchat = "element";
  };

  self.lib.test.testModules.defaults = {
    node.pkgsReadOnly = false;

    defaults =
      { lib, ... }:
      {
        imports = [
          selfLib.nixosModules.default
        ]
        ++ (builtins.attrValues selfLib.test.nixosModules);

        # NOTE: newer ceph makes 32 byte keys and kernels before 7.0 refuse
        # them; ceph-fuse also mounts faster, so tests use it unless they
        # test the kernel client
        toh.services.cephfs.mountDriver = lib.mkDefault "fuse";

        toh.meta.cluster.enable = true;

        # NOTE: the tests run the CLI as root, which only they allow, with the
        # secrets that sops installed on the machine, so that a test of a
        # service needs no OpenBao, and as a script, since nobody answers;
        # root has no login session in a test, so no runtime folder of its
        # own for the private files of the CLI, and /run is root's
        toh.programs.cli.environment = {
          TOH_CLI_ROOT = "true";
          TOH_CLI_SECRET_SOURCE = "sops";
          TOH_CLI_INTERACTION = "script";
          XDG_RUNTIME_DIR = "/run";
        };

        toh.capabilities = builtins.mapAttrs (_: implementation: {
          implementation = lib.mkDefault implementation;
        }) selfLib.test.implementations;
      };

    nodeDefaults =
      { config, lib, ... }:
      {
        # NOTE: the vm disk holds the file the ceph OSD keeps its data in,
        # on top of the 1024 MB the disk has by default
        virtualisation.diskSize = lib.mkIf config.toh.services.cephfs.enable (
          1024 + config.toh.services.cephfs.capacityInMB + 16
        );

        # NOTE: the test network gives every machine a static address, like
        # in the containers, which run no DHCP client; dhcpcd would listen on
        # port 68, which the firewall does not open
        networking.useDHCP = lib.mkDefault false;
      };

    containerDefaults =
      {
        pkgs,
        config,
        lib,
        ...
      }:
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

        # NOTE: resolvconf restarts nscd whenever it writes resolv.conf, to
        # empty its cache, and at boot it did that while nscd was still
        # starting; in a container that second start sometimes failed to
        # spawn, and then no target of the machine came up; nixos runs
        # nsncd, which keeps no cache, so the restart is not needed
        networking.resolvconf.extraConfig = ''
          libc_restart=true
        '';

        # NOTE: containers have no /dev/watchdog, and a watchdog bound in
        # from the host would reset the host
        toh.services.patroni.softwareWatchdog = false;

        # NOTE: containers cannot set the clock of the host, so chrony only
        # serves and tracks time there
        services.chrony.extraFlags = [ "-x" ];

        # NOTE: nixos starts sshd on demand in containers, but machines run
        # it as a daemon, and the tests should see the same units
        services.openssh.startWhenNeeded = false;

        # NOTE: ssh refuses included config files that root does not own,
        # and store files are not owned by root in the build sandbox; toh
        # does not use this proxy
        programs.ssh.systemd-ssh-proxy.enable = false;

        # NOTE: without pam, sshd refuses key logins to accounts locked
        # with a leading "!"; "*" still allows no password login
        users.users.${config.toh.meta.user.user}.hashedPassword = "*";

        # NOTE: pam does not work in the build sandbox, so tests could not
        # switch users; this is the same hack nixpkgs uses for login
        security.pam.services.su.text = ''
          auth sufficient ${pkgs.linux-pam}/lib/security/pam_permit.so
          account sufficient ${pkgs.linux-pam}/lib/security/pam_permit.so
          password sufficient ${pkgs.linux-pam}/lib/security/pam_permit.so
          session sufficient ${pkgs.linux-pam}/lib/security/pam_permit.so
        '';
      };
  };
}
