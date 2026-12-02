{ selfLib, ... }:

{
  self.nixosModules.services-maddy-apps = {
    flake = true;
    value =
      {
        config,
        ...
      }:
      let
        inherit
          (selfLib.apps.ofCapability config {
            service = "maddy";
            capability = "email";
            extend =
              { name, ... }:
              {
                ldapUser = config.toh.meta.ldap.users.${name};
              };
          })
          mergeByMachineApps
          ;
      in
      {
        config = {
          toh.meta.email.emails = mergeByMachineApps (
            { name, ldapUser, ... }:
            {
              ${name} = {
                address = selfLib.capabilities.email.makeAddress {
                  inherit name;
                  host = config.toh.meta.email.domain;
                };
                password = ldapUser.password;
              };
            }
          );

          toh.meta.ldap.apps = mergeByMachineApps (
            {
              name,
              user,
              group,
              ...
            }:
            {
              ${name} = {
                inherit user group;
                permissions = [ ];
              };
            }
          );
        };
      };
  };
}
