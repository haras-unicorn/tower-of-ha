{ lib, selfLib, ... }:

let
  /**
    The apps that use a capability, as lists with the name of each app in it,
    and the helpers that merge a definition for each app into an option:
    mergeByClusterApps for the apps of the whole cluster, on the machines that
    run the service, and mergeByMachineApps for the apps of this machine, when
    any machine of the cluster runs the service. extend adds attributes to
    each app, or replaces them, from its name, its index in the list and the
    app itself. mergeAppUsers makes
    every app a user of the service, with the given fields of the app: the
    apps of this machine install the secrets of their user, and the apps of
    the cluster generate them.
  */
  ofCapability =
    config:
    {
      service,
      capability,
      extend ? _: { },
    }:
    let
      toList =
        apps:
        lib.imap0 (
          index:
          { name, value }:
          value
          // {
            inherit name;
          }
          // extend { inherit index name value; }
        ) (lib.attrsToList apps);

      clusterApps = toList (
        builtins.zipAttrsWith (_: builtins.head) (
          builtins.map (
            machine: machine.config.toh.capabilities.${capability}.apps
          ) config.toh.meta.cluster.machineList
        )
      );

      machineApps = toList config.toh.capabilities.${capability}.apps;

      runsService = config.toh.services.${service}.enable;

      anyMachines = selfLib.cluster.anyServiceMachines config service;

      mergeByClusterApps =
        forEachApp: lib.mkIf runsService (lib.mkMerge (builtins.map forEachApp clusterApps));

      mergeByMachineApps =
        forEachApp: lib.mkIf anyMachines (lib.mkMerge (builtins.map forEachApp machineApps));

      mergeAppUsers =
        fields:
        let
          appUser = secretsFlag: app: {
            ${app.name} = lib.getAttrs fields app // {
              ${secretsFlag} = true;
            };
          };
        in
        lib.mkMerge [
          (mergeByMachineApps (appUser "installSecrets"))
          (mergeByClusterApps (appUser "generateSecrets"))
        ];
    in
    {
      inherit
        clusterApps
        machineApps
        mergeByClusterApps
        mergeByMachineApps
        mergeAppUsers
        ;
    };

  exampleConfig = {
    toh.services.forgejo.enable = false;
    toh.capabilities.git.apps.local.user = "local";
    toh.meta.cluster.machineList = [
      {
        config.toh.capabilities.git.apps.local.user = "local";
        config.toh.services.forgejo.enable = false;
      }
      {
        config.toh.capabilities.git.apps.remote.user = "remote";
        config.toh.services.forgejo.enable = true;
      }
    ];
  };

  exampleApps = ofCapability exampleConfig {
    service = "forgejo";
    capability = "git";
  };
in
{
  self.lib.apps = {
    inherit ofCapability;
  };

  self.unitTests.apps = {
    test-cluster-apps = {
      expr = exampleApps.clusterApps;
      expected = [
        {
          name = "local";
          user = "local";
        }
        {
          name = "remote";
          user = "remote";
        }
      ];
    };

    test-machine-apps-extended = {
      expr =
        (ofCapability exampleConfig {
          service = "forgejo";
          capability = "git";
          extend = { index, ... }: { inherit index; };
        }).machineApps;
      expected = [
        {
          name = "local";
          user = "local";
          index = 0;
        }
      ];
    };

    test-machine-apps-extended-from-the-app = {
      expr =
        (ofCapability exampleConfig {
          service = "forgejo";
          capability = "git";
          extend = { value, ... }: { user = "${value.user}-extended"; };
        }).machineApps;
      expected = [
        {
          name = "local";
          user = "local-extended";
        }
      ];
    };

    test-merge-by-machine-apps = {
      expr = exampleApps.mergeByMachineApps ({ name, ... }: name);
      expected = lib.mkIf true (lib.mkMerge [ "local" ]);
    };

    test-merge-app-users = {
      expr = exampleApps.mergeAppUsers [ "user" ];
      expected = lib.mkMerge [
        (lib.mkIf true (
          lib.mkMerge [
            {
              local = {
                user = "local";
                installSecrets = true;
              };
            }
          ]
        ))
        (lib.mkIf false (
          lib.mkMerge [
            {
              local = {
                user = "local";
                generateSecrets = true;
              };
            }
            {
              remote = {
                user = "remote";
                generateSecrets = true;
              };
            }
          ]
        ))
      ];
    };

    test-merge-by-cluster-apps-off = {
      expr = exampleApps.mergeByClusterApps ({ name, ... }: name);
      expected = lib.mkIf false (
        lib.mkMerge [
          "local"
          "remote"
        ]
      );
    };
  };
}
