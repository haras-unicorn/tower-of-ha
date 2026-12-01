{ selfLib, ... }:

{
  self.nixosModules.services-ceph-mounts = {
    flake = true;
    value =
      {
        lib,
        pkgs,
        config,
        utils,
        ...
      }:
      let
        cephPackage = pkgs.ceph;

        anyMachines = selfLib.cluster.anyServiceMachines config "cephfs";

        monDaemons = builtins.map (daemon: "ceph-mon-${daemon}.service") config.services.ceph.mon.daemons;

        cfg = config.toh.services.cephfs;

        mounts = config.toh.meta.filesystem.mounts;

        anyMounts = builtins.length (builtins.attrNames mounts) != 0;

        mountSource =
          directory:
          if cfg.mountDriver == "fuse" then
            {
              what = "none";
              type = "fuse.ceph";
              options = "ceph.id=admin,ceph.client_fs=ceph,ceph.client_mountpoint=${directory}";
            }
          else
            {
              what = "admin@.ceph=${directory}";
              type = "ceph";
              # NOTE: the kernel client of a machine that the metadata servers
              # evicted, like while it was cut off, then connects again with
              # what it held in its cache dropped, instead of staying gone
              options = "recover_session=clean";
            };

        watchedMounts = lib.mapAttrsToList (path: _: {
          inherit path;
          unit = "${utils.escapeSystemdPath path}.mount";
        }) mounts;

        mergeByMount =
          forEachMount:
          lib.mkMerge (
            builtins.map (
              { name, value }:
              let
                baseName = builtins.replaceStrings [ "/" ] [ "-" ] (lib.removePrefix "/" name);
              in
              forEachMount (
                {
                  path = name;
                  name = baseName;
                  preMount = "ceph-pre-mount-${baseName}";
                  postMount = "ceph-post-mount-${baseName}";
                  # NOTE: systemd escapes a dash inside a path component, so the
                  # unit of '/var/lib/matrix-synapse' is not named like its path
                  # with the slashes swapped
                  mount = utils.escapeSystemdPath name;
                }
                // value
              )
            ) (lib.attrsToList mounts)
          );
      in
      {
        options.toh.services.cephfs = {
          mountDriver = lib.mkOption {
            type = lib.types.enum [
              "kernel"
              "fuse"
            ];
            default = "kernel";
            description = ''
              How machines mount CephFS. The kernel client is faster, ceph-fuse
              runs in user space and needs no kernel support for the key type.
            '';
          };

          fuseExitTimeout = lib.mkOption {
            type = lib.types.ints.positive;
            default = 10;
            description = ''
              Seconds a ceph-fuse has to exit once the mount watch forced its
              mount off. One that still runs then is killed: it waits to close
              its session with the metadata servers, which a machine without a
              quorum never can, and that keeps the machine from shutting down.
            '';
          };

          mountWatch = {
            interval = lib.mkOption {
              type = lib.types.ints.positive;
              default = 5;
              description = ''
                Seconds between two checks of every CephFS mount of a machine.
                A mount whose client is gone, like a ceph-fuse that the
                metadata servers evicted while the machine was cut off, is
                mounted again, and what ran on it is started again.
              '';
            };

            timeout = lib.mkOption {
              type = lib.types.ints.positive;
              default = 5;
              description = ''
                Seconds a mount has to answer a check. One that takes longer is
                left alone and checked again, because a mount also takes long
                while the metadata servers fail over.
              '';
            };

            stopTimeout = lib.mkOption {
              type = lib.types.ints.positive;
              default = 30;
              description = ''
                Seconds a mount has to answer when the mount watch stops, like
                when the machine shuts down. One that takes longer is forced
                off, because what waits on it could not stop otherwise, like on
                the last machine of a cluster, which has no quorum left. It is
                longer than a failover of the metadata servers takes, since a
                forced mount drops what was not written yet.
              '';
            };
          };
        };

        config = {
          toh.meta.filesystem = {
            type = lib.mkIf anyMachines "cephfs";
          };

          system.fsPackages = lib.mkIf anyMounts [ cephPackage ];

          systemd.tmpfiles.rules = mergeByMount (
            {
              path,
              user,
              group,
              mode,
              ...
            }:
            [
              "d ${path} ${mode} ${user} ${group} -"
            ]
          );

          toh.overlays = lib.mkIf anyMounts (
            selfLib.cli.makeOverlays {
              name = "cephfs-mount-watch";
              runtimeInputs = (
                pkgs: [
                  pkgs.coreutils
                  pkgs.util-linux
                  pkgs.systemd
                  pkgs.procps
                ]
              );
              textFile = ./mount-watch.nu;
              textVariables = {
                TOH_CEPHFS_MOUNT_WATCH_MOUNTS = builtins.toJSON watchedMounts;
                TOH_CEPHFS_MOUNT_WATCH_INTERVAL = builtins.toString cfg.mountWatch.interval;
                TOH_CEPHFS_MOUNT_WATCH_TIMEOUT = builtins.toString cfg.mountWatch.timeout;
                TOH_CEPHFS_MOUNT_WATCH_STOP_TIMEOUT = builtins.toString cfg.mountWatch.stopTimeout;
                TOH_CEPHFS_MOUNT_WATCH_FUSE = builtins.toJSON (cfg.mountDriver == "fuse");
                TOH_CEPHFS_FUSE_EXIT_TIMEOUT = builtins.toString cfg.fuseExitTimeout;
              };
            }
          );

          systemd.services = lib.mkMerge [
            (lib.mkIf anyMounts {
              ceph-mount-watch = {
                description = "Mount CephFS again where its client is gone";
                wantedBy = [ "multi-user.target" ];
                serviceConfig = {
                  ExecStart = "${pkgs.tohPackages.cephfs-mount-watch}/bin/cephfs-mount-watch";
                  ExecStop = "${pkgs.tohPackages.cephfs-mount-watch}/bin/cephfs-mount-watch stop";
                  # NOTE: the stop waits for the mounts and then for every
                  # ceph-fuse in turn, and gets one interval more for the rest
                  TimeoutStopSec =
                    cfg.mountWatch.stopTimeout
                    + cfg.fuseExitTimeout * builtins.length watchedMounts
                    + cfg.mountWatch.interval;
                  Restart = "always";
                };
              };
            })
            (mergeByMount (
              {
                preMount,
                postMount,
                erase,
                path,
                user,
                group,
                directory,
                mode,
                ...
              }:
              let
                afterServices = [
                  "toh-network-online.target"
                  "toh-time-synchronized.target"
                ]
                ++ lib.optionals cfg.enable (
                  [
                    "ceph-fs-ensure-volume.service"
                  ]
                  ++ monDaemons
                );
              in
              {
                ${preMount} = {
                  description = "Pre mount CephFS at '${path}'";
                  wantedBy = afterServices;
                  after = afterServices;
                  requires = afterServices;
                  path = [ cephPackage ];
                  # NOTE: cephfs-shell imports distro, which the python env of
                  # nixpkgs' ceph lacks; adding it there rebuilds all of ceph
                  environment.PYTHONPATH = lib.makeSearchPath cephPackage.pythonEnv.sitePackages [
                    cephPackage.pythonEnv.pkgs.distro
                  ];
                  script = ''
                    ${lib.optionalString erase ''
                      shopt -s extglob
                      shopt -s dotglob
                      rm -rf "${path}"/*
                      shopt -u extglob
                      shopt -u dotglob
                    ''}

                    while ! ceph fs status --format json \
                      | grep '"state": "active"' >/dev/null 2>&1; do
                      echo "Waiting for MDS..."
                      sleep 1
                    done

                    # NOTE: mkdir -p stops with ObjectExists when another mount
                    # makes one of the parents at the same time, before it made
                    # the directory itself, so it runs until the directory is there
                    until cephfs-shell "stat '${directory}'" >/dev/null 2>&1; do
                      if ! cephfs-shell "mkdir -p -m ${mode} '${directory}'"; then
                        echo "Could not make '${directory}' yet, trying again..."
                        sleep 1
                      fi
                    done
                  '';
                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                  };
                };

                ${postMount} = {
                  description = "Post mount CephFS at '${path}'";
                  wantedBy = afterServices;
                  after = afterServices;
                  requires = afterServices;
                  path = [ cephPackage ];
                  script = ''
                    chown ${user}:${group} '${path}'
                  '';
                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                  };
                };
              }
            ))
          ];

          systemd.mounts = mergeByMount (
            {
              path,
              preMount,
              postMount,
              directory,
              ...
            }:
            [
              (
                mountSource directory
                // {
                  where = path;
                  wantedBy = [
                    "${preMount}.service"
                    "${postMount}.service"
                  ];
                  bindsTo = [
                    "${preMount}.service"
                    "${postMount}.service"
                  ];
                  after = [ "${preMount}.service" ];
                  before = [ "${postMount}.service" ];
                  unitConfig.DefaultDependencies = false;
                }
              )
            ]
          );

          systemd.targets.toh-filesystem-online = mergeByMount (
            {
              preMount,
              postMount,
              mount,
              ...
            }:
            {
              wantedBy = [
                "${preMount}.service"
                "${mount}.mount"
                "${postMount}.service"
              ];
              bindsTo = [
                "${preMount}.service"
                "${mount}.mount"
                "${postMount}.service"
              ];
              after = [
                "${preMount}.service"
                "${mount}.mount"
                "${postMount}.service"
              ];
            }
          );

          users.groups.fuse = lib.mkIf anyMounts { };
          users.users.ceph = lib.mkIf anyMounts {
            extraGroups = [ "fuse" ];
          };
          programs.fuse.userAllowOther = true;

          toh.services.cephfs.createUserGroup = lib.mkIf anyMounts true;
          toh.services.cephfs.installAdminKeyring = lib.mkIf anyMounts true;
        };
      };
  };
}
