{
  # NOTE: what the machines of a test change because they run in a test, as
  # containers in the build sandbox, and not on hardware; a VM test of tier 3
  # covers the real thing
  self.lib.test.testModules.workarounds = {
    defaults =
      { lib, ... }:
      {
        # NOTE: newer ceph makes 32 byte keys and kernels before 7.0 refuse
        # them; ceph-fuse also mounts faster, so tests use it unless they
        # test the kernel client
        toh.services.cephfs.mountDriver = lib.mkDefault "fuse";

        # NOTE: nixpkgs fails to build the info pages of gzip with
        # install-info
        documentation.info.enable = false;
      };

    containerDefaults =
      { pkgs, config, ... }:
      {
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
