{ selfLib, ... }:

{
  self.nixosModules.services-lldap-apps = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        name = "lldap";
        owner = name;
        group = name;

        inherit
          (selfLib.apps.ofCapability config {
            service = "lldap";
            capability = "ldap";
          })
          mergeByClusterApps
          mergeByMachineApps
          ;
      in
      {
        toh.capabilities.ldap.users = mergeByMachineApps (
          { name, ... }:
          {
            ${name} = {
              dn = "uid=${name},ou=people,${config.toh.capabilities.ldap.baseDistinguishedName}";
              password = config.sops.secrets."lldap-user-${name}-pass".path;
              passwordKey = config.sops.secrets."lldap-user-${name}-pass".key;
            };
          }
        );

        toh.services.lldap.init.userConfigs = mergeByClusterApps (
          { name, permissions, ... }:
          [
            {
              id = name;
              email = "${name}@${config.toh.capabilities.email.domain}";
              password_file = config.sops.secrets."lldap-app-${name}-pass".path;
              displayName = name;
              groups = builtins.filter (permission: permission != null) (
                builtins.map (
                  permission:
                  if permission == selfLib.capabilities.ldap.permissions.readOnly then
                    "lldap_strict_readonly"
                  else if permission == selfLib.capabilities.ldap.permissions.passwordChange then
                    "lldap_password_manager"
                  else
                    builtins.throw "Case not handled for permission '${permission}'"
                ) permissions
              );
            }
          ]
        );

        sops.secrets = lib.mkMerge [
          (mergeByClusterApps (
            { name, ... }:
            {
              "lldap-app-${name}-pass" = {
                inherit owner group;
                mode = selfLib.sops.modes.private;
              };
            }
          ))
          (mergeByMachineApps (
            { name, ... }@app:
            {
              "lldap-user-${name}-pass" = {
                owner = app.user;
                group = app.group;
                mode = selfLib.sops.modes.private;
              };

            }
          ))
        ];

        cryl.machineSteps = lib.mkMerge [
          (mergeByClusterApps (
            { name, ... }:
            {
              "lldap-app-${name}-pass" = [
                (selfLib.cryl.fromRun {
                  "lldap-app-${name}-pass" = "lldap-${name}-pass";
                })
              ];
            }
          ))
          (mergeByMachineApps (
            { name, ... }:
            {
              "lldap-user-${name}-pass" = [
                (selfLib.cryl.fromRun {
                  "lldap-user-${name}-pass" = "lldap-${name}-pass";
                })
              ];
            }
          ))
        ];

        cryl.runSteps = mergeByClusterApps (
          { name, ... }:
          {
            "lldap-${name}" = lib.mkBefore [
              {
                step = "key";
                name = "lldap-${name}-pass";
              }
            ];
          }
        );
      };
  };
}
