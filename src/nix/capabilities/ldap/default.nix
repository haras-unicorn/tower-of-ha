{ selfLib, ... }:

{
  self.lib.programs.cli.parts.ldap = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.ldap = ./preview.toml;

  self.lib.capabilities.ldap = {
    permissions = {
      readOnly = "read-only";
      passwordChange = "password-change";
    };
  };

  self.nixosModules.capabilities-ldap = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.capabilities.ldap;
      in
      {
        config = lib.mkIf (selfLib.implementing.provided config "ldap") {
          toh.programs.cli.parts.ldap = lib.mkMerge [
            selfLib.programs.cli.parts.ldap
            {
              runtimeInputs = [ pkgs.openldap ];
              textVariables = {
                TOH_CLI_LDAP = builtins.toJSON {
                  inherit (cfg)
                    url
                    baseDistinguishedName
                    additionalUsersDn
                    userObjectClass
                    usernameAttribute
                    displayNameAttribute
                    mailAttribute
                    userUidNumber
                    userGidNumber
                    userHomeDirectory
                    userShell
                    logins
                    ;
                };
              };
            }
          ];
        };

        options.toh.capabilities = {
          ldap = {
            enable = lib.mkEnableOption "serving the ldap capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "ldap");
              default = null;
              description = ''
                The implementation of the ldap capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            baseDistinguishedName = lib.mkOption {
              type = lib.types.str;
              description = "LDAP base distinguished name";
            };
            adminDistinguishedName = lib.mkOption {
              type = lib.types.str;
              description = "LDAP admin user distinguished name";
            };
            adminPassword = lib.mkOption {
              type = lib.types.str;
              description = "Admin password secret";
            };
            ssl = lib.mkOption {
              type = lib.types.bool;
              description = "Whether to use LDAPS";
            };
            host = lib.mkOption {
              type = lib.types.str;
              description = "LDAP server host";
            };
            port = lib.mkOption {
              type = lib.types.port;
              description = "LDAP server port";
            };
            url = lib.mkOption {
              type = lib.types.str;
              description = "LDAP connection URL for clients";
            };
            additionalUsersDn = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Additional users DN";
            };
            additionalGroupsDn = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Additional groups DN";
            };
            usernameAttribute = lib.mkOption {
              type = lib.types.str;
              description = "LDAP username attribute";
            };
            displayNameAttribute = lib.mkOption {
              type = lib.types.str;
              description = "LDAP display name attribute";
            };
            mailAttribute = lib.mkOption {
              type = lib.types.str;
              description = "LDAP mail attribute";
            };
            memberOfAttribute = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "LDAP memberOf attribute";
            };
            groupNameAttribute = lib.mkOption {
              type = lib.types.str;
              description = "LDAP group name attribute";
            };
            adminGroup = lib.mkOption {
              type = lib.types.str;
              example = "admin";
              description = ''
                The group whose members administer the directory, and so
                decide who is in every other group; what trusts the directory
                to say who its admins are trusts this group
              '';
            };
            userObjectClass = lib.mkOption {
              type = lib.types.str;
              description = "LDAP user object class";
            };
            groupObjectClass = lib.mkOption {
              type = lib.types.str;
              description = "LDAP group object class";
            };
            groupMemberAttribute = lib.mkOption {
              type = lib.types.str;
              description = "LDAP group member attribute";
            };
            schema = lib.mkOption {
              type = lib.types.enum [
                "rfc2307"
                "rfc2307bis"
              ];
              description = ''
                How the directory names the members of a group: by their name
                (`rfc2307`) or by their distinguished name (`rfc2307bis`)
              '';
            };
            idMapping = lib.mkOption {
              type = lib.types.bool;
              description = "Whether to generate UIDs/GIDs for LDAP entries";
            };
            ignoredUsers = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = "Users to hide from NSS";
            };
            ignoredGroups = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = "Groups to hide from NSS";
            };
            userUidNumber = lib.mkOption {
              type = lib.types.str;
              description = "LDAP attribute for the user's UID number";
            };
            userGidNumber = lib.mkOption {
              type = lib.types.str;
              description = "LDAP attribute for the user's GID number";
            };
            userHomeDirectory = lib.mkOption {
              type = lib.types.str;
              description = "LDAP attribute for the user's home directory";
            };
            userShell = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "LDAP attribute for the user's shell";
            };
            groupGidNumber = lib.mkOption {
              type = lib.types.str;
              description = "LDAP attribute for the group's GID number";
            };
            apps = lib.mkOption {
              description = "LDAP applications to create users for";
              default = { };
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, ... }:
                  {
                    options = {
                      user = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "LDAP password owner linux user";
                      };
                      group = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "LDAP password owner linux group";
                      };
                      permissions = lib.mkOption {
                        type = lib.types.listOf (
                          lib.types.enum (builtins.attrValues selfLib.capabilities.ldap.permissions)
                        );
                        description = "LDAP permissions for the user";
                      };
                    };
                  }
                )
              );
            };
            users = lib.mkOption {
              description = "LDAP users for applications";
              default = { };
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    dn = lib.mkOption {
                      type = lib.types.str;
                      description = "Full distinguished name of the LDAP user";
                    };
                    password = lib.mkOption {
                      type = lib.types.path;
                      description = "Path to LDAP user password";
                    };
                    passwordKey = lib.mkOption {
                      type = lib.types.str;
                      example = "ldap-alice-pass";
                      description = "The key in cryl of the password";
                    };
                  };
                }
              );
            };
            logins = lib.mkOption {
              default = { };
              description = ''
                How the CLI binds to the directory as each user, by the keys in
                cryl of the secrets of the user, which the implementation sets.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    distinguishedName = lib.mkOption {
                      type = lib.types.str;
                      example = "uid=admin,ou=people,dc=example,dc=com";
                      description = "The distinguished name the user binds as";
                    };

                    password = lib.mkOption {
                      type = lib.types.str;
                      example = "ldap-admin-pass";
                      description = "The key of the password";
                    };
                  };
                }
              );
            };
          };
        };
      };
  };
}
