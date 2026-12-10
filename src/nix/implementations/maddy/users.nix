{ selfLib, ... }:

{
  self.nixosModules.services-maddy-users = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      {
        config = lib.mkIf (selfLib.implementing.provides config "email" "maddy") {
          toh.programs.cli.parts.maddy = {
            runtimeInputs = [
              pkgs.himalaya
            ];
            textFile = ./users.nu;
            textVariables = {
              TOH_CLI_MADDY_USERS = builtins.toJSON config.toh.capabilities.ldap.users;
              TOH_CLI_EMAIL_DOMAIN = config.toh.capabilities.email.domain;
            };
          };
        };
      };
  };
}
