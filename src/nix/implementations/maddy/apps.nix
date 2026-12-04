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
                ldapUser = config.toh.capabilities.ldap.users.${name};
              };
          })
          mergeByMachineApps
          ;
      in
      {
        config = {
          toh.capabilities.email.emails = mergeByMachineApps (
            { name, ldapUser, ... }:
            {
              ${name} = {
                address = selfLib.capabilities.email.makeAddress {
                  inherit name;
                  host = config.toh.capabilities.email.domain;
                };
                password = ldapUser.password;
              };
            }
          );

          toh.capabilities.ldap.apps = mergeByMachineApps (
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
