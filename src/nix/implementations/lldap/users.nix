{ selfLib, ... }:

{
  self.nixosModules.services-lldap-users = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.lldap;

        ldap = config.toh.capabilities.ldap;

        name = "lldap";
        owner = name;
        group = name;
      in
      {
        options.toh.services = {
          lldap = {
            installAdminSecret = lib.mkEnableOption "LLDAP admin secret installation";

            generateAdminSecret = lib.mkEnableOption "LLDAP admin secret generation";
          };
        };

        config = lib.mkMerge [
          (lib.mkIf (selfLib.implementing.provides config "ldap" "lldap") {
            toh.capabilities.ldap.logins.admin = {
              distinguishedName = ldap.adminDistinguishedName;
              password = "lldap-admin-pass";
            };
          })
          (lib.mkIf cfg.installAdminSecret {
            services.lldap.environment = {
              LLDAP_LDAP_USER_PASS_FILE = config.toh.meta.sops.secrets."lldap-admin-pass".path;
            };

            toh.capabilities.ldap.adminPassword = config.toh.meta.sops.secrets."lldap-admin-pass".path;

            toh.meta.sops.secrets."lldap-admin-pass" = {
              inherit owner group;
              mode = "0400";
            };

            toh.services.lldap.createUserGroup = true;
            toh.services.lldap.generateAdminSecret = true;
          })
          (lib.mkIf cfg.generateAdminSecret {
            toh.meta.cryl.machine = [
              {
                lldap-admin = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/lldap-admin-pass";
                        to = "lldap-admin-pass";
                      };
                    }
                  ];
                };
              }
            ];

            toh.meta.cryl.cluster = [
              {
                lldap-admin = {
                  generations = [
                    {
                      generator = "key";
                      arguments = {
                        name = "lldap-admin-pass";
                      };
                    }
                  ];
                };
              }
            ];
          })
        ];
      };
  };
}
