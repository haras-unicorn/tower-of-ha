{ selfLib, ... }:

let
  baseTargets = [
    "toh-network-online.target"
    "toh-name-service-online.target"
    "toh-time-synchronized.target"
  ];

  capabilityTargets = builtins.listToAttrs (
    builtins.map
      (capability: {
        name = "toh-${capability}-online";
        value = selfLib.systemd.dependsOn baseTargets;
      })
      [
        "config"
        "database"
        "filesystem"
        "ldap"
        "kv"
        "oidc"
        "s3"
        "email"
        "git"
        "chat"
      ]
  );

  targets = {
    toh-secrets-initialized = selfLib.systemd.dependsOn [ "local-fs.target" ];

    toh-network-online = selfLib.systemd.dependsOn [ "network-online.target" ];

    toh-name-service-online = selfLib.systemd.dependsOn [
      "toh-network-online.target"
      "nss-lookup.target"
    ];

    toh-time-synchronized = selfLib.systemd.dependsOn [
      "network-online.target"
      "nss-lookup.target"
      "time-sync.target"
    ];
  }
  // capabilityTargets;

  pulledInBy = unit: {
    wantedBy = [ unit ];
    before = [ unit ];
  };

  dependants = builtins.mapAttrs (_: _: pulledInBy "multi-user.target") targets // {
    toh-secrets-initialized = pulledInBy "sysinit.target";
  };
in
{
  # NOTE: the targets that the services of a cluster wait on and bind
  # themselves to, like `toh-database-online.target`, which every machine
  # has, whatever it serves; the services add what each target waits for
  self.nixosModules.cluster-targets = {
    flake = true;
    value =
      { lib, config, ... }:
      {
        config = lib.mkIf config.toh.meta.cluster.enable {
          systemd.targets = lib.mkMerge [
            targets
            dependants
          ];
        };
      };
  };
}
