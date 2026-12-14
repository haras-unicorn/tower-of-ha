{ selfLib, ... }:

{
  self.nixosModules.services-cephfs-users = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.cephfs;

        machines = selfLib.cluster.serviceMachines config "cephfs";
        monitorAddresses = builtins.concatStringsSep " " (
          builtins.map selfLib.services.cephfs.monitorAddress machines
        );
        fsid = config.toh.services.cephfs.fsid;
      in
      {
        options.toh.services = {
          cephfs = {
            installAdminKeyring = lib.mkEnableOption "CephFS admin keyring installation";

            generateAdminKeyring = lib.mkEnableOption "CephFS admin keyring generation";
          };
        };

        config = lib.mkMerge [
          # NOTE: the CLI acts as the admin, like every mount, until the ACL
          # of step 12 gives it a client of its own
          (lib.mkIf (selfLib.implementing.provides config "filesystem" "cephfs") {
            toh.capabilities.filesystem.backup = {
              name = "ceph";
              monitors = monitorAddresses;
              user = "admin";
              key = "cephfs-admin-key";
            };
          })
          (lib.mkIf
            (config.toh.programs.cli.enable && selfLib.implementing.provides config "filesystem" "cephfs")
            {
              toh.meta.sops.secrets."cephfs-admin-key" = {
                owner = config.toh.meta.user.user;
                mode = "0400";
              };

              toh.meta.cryl.machine = [
                {
                  cephfs-admin-cli = {
                    generations = [
                      {
                        generator = "copy";
                        arguments = {
                          from = "cluster/cephfs-admin-key";
                          to = "cephfs-admin-key";
                        };
                      }
                    ];
                  };
                }
              ];
            }
          )
          (lib.mkIf cfg.installAdminKeyring {
            toh.services.cephfs.generateAdminKeyring = true;

            environment.etc."ceph/ceph.conf" = lib.mkIf (!cfg.enable) {
              user = "ceph";
              group = "ceph";
              mode = "0400";
              text = ''
                [global]
                fsid = ${fsid}
                mon host = ${monitorAddresses}
              '';
            };

            toh.meta.sops.secrets."cephfs-admin-keyring" = {
              path = "/etc/ceph/ceph.client.admin.keyring";
              owner = "ceph";
              group = "ceph";
              mode = "0400";
            };
          })
          (lib.mkIf cfg.generateAdminKeyring {
            toh.meta.cryl.machine = [
              {
                cephfs-admin = {
                  generations = [
                    {
                      generator = "mustache";
                      arguments = {
                        name = "cephfs-admin-keyring";
                        renew = true;
                        listing = {
                          type = "map";
                          value = {
                            CEPH_ADMIN_KEY = "cluster/cephfs-admin-key";
                          };
                        };
                        template = ''
                          [client.admin]
                          key = {{{CEPH_ADMIN_KEY}}}
                          caps mon = "allow *"
                          caps osd = "allow *"
                          caps mds = "allow *"
                          caps mgr = "allow *"
                        '';
                      };
                    }
                  ];
                };
              }
            ];

            toh.meta.cryl.cluster = [
              {
                cephfs-admin = {
                  generations = [
                    {
                      generator = "ceph-key";
                      arguments.name = "cephfs-admin-key";
                    }
                  ];
                };
              }
            ];
          })
        ];
      };
  };
}
