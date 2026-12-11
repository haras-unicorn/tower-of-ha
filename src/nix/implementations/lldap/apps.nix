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
              password = config.toh.meta.sops.secrets."lldap-user-${name}-pass".path;
              passwordKey = config.toh.meta.sops.secrets."lldap-user-${name}-pass".key;
            };
          }
        );

        toh.services.lldap.init.userConfigs = mergeByClusterApps (
          { name, permissions, ... }:
          [
            {
              id = name;
              email = "${name}@${config.toh.capabilities.email.domain}";
              password_file = config.toh.meta.sops.secrets."lldap-app-${name}-pass".path;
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

        toh.meta.sops.secrets = lib.mkMerge [
          (mergeByClusterApps (
            { name, ... }:
            {
              "lldap-app-${name}-pass" = {
                inherit owner group;
                mode = "0400";
              };
            }
          ))
          (mergeByMachineApps (
            { name, ... }@app:
            {
              "lldap-user-${name}-pass" = {
                owner = app.user;
                group = app.group;
                mode = "0400";
              };

            }
          ))
        ];

        toh.meta.cryl.machine = lib.mkMerge [
          (mergeByClusterApps (
            { name, ... }:
            [
              {
                "lldap-app-${name}-pass" = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/lldap-${name}-pass";
                        to = "lldap-app-${name}-pass";
                      };
                    }
                  ];
                };
              }
            ]
          ))
          (mergeByMachineApps (
            { name, ... }:
            [
              {
                "lldap-user-${name}-pass" = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/lldap-${name}-pass";
                        to = "lldap-user-${name}-pass";
                      };
                    }
                  ];
                };
              }
            ]
          ))
        ];

        toh.meta.cryl.cluster = mergeByClusterApps (
          { name, ... }:
          [
            {
              "lldap-${name}" = {
                generations = [
                  {
                    generator = "key";
                    arguments = {
                      name = "lldap-${name}-pass";
                    };
                  }
                ];
              };
            }
          ]
        );
      };
  };
}
