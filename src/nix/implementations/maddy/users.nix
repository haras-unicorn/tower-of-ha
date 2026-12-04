{
  self.nixosModules.services-maddy-users = {
    flake = true;
    value =
      {
        config,
        pkgs,
        ...
      }:
      {
        config = {
          toh.programs.cli.parts.maddy = {
            runtimeInputs = [
              pkgs.himalaya
            ];
            textFile = ./users.nu;
            textVariables = {
              TOH_MADDY_USERS = builtins.toJSON config.toh.capabilities.ldap.users;
            };
          };
        };
      };
  };
}
