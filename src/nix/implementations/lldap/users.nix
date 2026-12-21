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
            cryl.machineSteps.lldap-admin = [
              (selfLib.cryl.fromRun {
                "lldap-admin-pass" = "lldap-admin-pass";
              })
            ];

            cryl.runSteps.lldap-admin = lib.mkBefore [
              {
                step = "key";
                name = "lldap-admin-pass";
              }
            ];
          })
        ];
      };
  };
}
