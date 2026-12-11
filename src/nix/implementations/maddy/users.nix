{ selfLib, ... }:

{
  self.nixosModules.services-maddy-users = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        email = config.toh.capabilities.email;

        # NOTE: Maddy has a mailbox for itself and for every email app, and
        # each of them logs in as its user in LDAP
        hasMailbox = name: _: name == "maddy" || email.apps ? ${name};
        mailboxUsers = lib.filterAttrs hasMailbox config.toh.capabilities.ldap.users;
      in
      {
        config = lib.mkIf (selfLib.implementing.provides config "email" "maddy") {
          toh.capabilities.email.logins = builtins.mapAttrs (name: ldapUser: {
            address = selfLib.capabilities.email.makeAddress {
              inherit name;
              host = email.domain;
            };
            password = ldapUser.passwordKey;
          }) mailboxUsers;
        };
      };
  };
}
