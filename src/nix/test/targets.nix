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
in
{
  self.lib.test.nixosModules.targets = {
    systemd.targets = targets;
  };

  self.lib.test.nixosModules.target-dependants = {
    systemd.targets = builtins.mapAttrs (_: _: pulledInBy "multi-user.target") targets // {
      toh-secrets-initialized = pulledInBy "sysinit.target";
    };
  };
}
