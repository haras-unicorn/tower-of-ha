{ selfLib, ... }:

{
  self.nixosModules.services-lldap = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.lldap;

        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.ldap.endpoint;

        proxyUrl = selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.ldap.endpoint { };

        format = pkgs.formats.toml { };

        httpPort = cfg.httpPort;
        ldapPort = cfg.ldapPort;

        name = "lldap";
        owner = name;
        group = name;

        baseDistinguishedName = builtins.concatStringsSep "," (
          builtins.map (component: "dc=${component}") (lib.splitString "." config.toh.meta.domains.topLevel)
        );

        adminName = "admin";
      in
      {
        imports = [ (selfLib.implementing.follow "ldap" "lldap") ];

        options.toh.services = {
          lldap = {
            enable = lib.mkEnableOption "LLDAP";

            createUserGroup = lib.mkEnableOption "LLDAP user and group creation";

            httpPort = lib.mkOption {
              type = lib.types.port;
              default = 17170;
              description = "Port of the web interface and the API of LLDAP.";
            };

            ldapPort = lib.mkOption {
              type = lib.types.port;
              default = 3890;
              description = "Port of the LDAP server of LLDAP.";
            };

            retrySeconds = lib.mkOption {
              type = lib.types.ints.positive;
              default = 5;
              description = ''
                Seconds before LLDAP starts again after it failed. On a new
                database, every machine creates the default groups at its first
                start, and the ones that lose the race fail; the next start finds
                the groups there.
              '';
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf cfg.createUserGroup {
            users.groups.${group} = { };

            users.users.${owner} = {
              group = group;
              isSystemUser = true;
            };
          })
          (lib.mkIf (selfLib.implementing.provides config "ldap" "lldap") {
            toh.capabilities.ldap = {
              host = proxyAttrs.host;
              port = proxyAttrs.port;
              ssl = proxyAttrs.protocol == "ldaps";
              url = proxyUrl;

              baseDistinguishedName = baseDistinguishedName;
              # NOTE: all users are under ou=people + base DN
              adminDistinguishedName = "uid=admin,ou=people,${baseDistinguishedName}";

              additionalUsersDn = "ou=people";
              userObjectClass = "posixAccount";
              usernameAttribute = "uid";
              displayNameAttribute = "cn";
              mailAttribute = "mail";
              memberOfAttribute = "memberOf";
              userUidNumber = "uidNumber";
              userGidNumber = "gidNumber";
              userHomeDirectory = "homeDirectory";
              userShell = "unixShell";
              ignoredUsers = [
                "admin"
                "root"
              ];

              additionalGroupsDn = "ou=groups";
              groupObjectClass = "groupOfNames";
              groupNameAttribute = "cn";
              adminGroup = "lldap_admin";
              groupGidNumber = "gidNumber";
              groupMemberAttribute = "member";
              schema = "rfc2307bis";
              idMapping = false;
              ignoredGroups = [
                "admin"
                "root"
              ];
            };
          })
          (lib.mkIf cfg.enable {
            environment.systemPackages = [
              config.services.lldap.package
              pkgs.openldap
            ];

            services.lldap.enable = true;

            services.lldap.settings = {
              ldap_host = config.toh.meta.network.ip;
              ldap_port = ldapPort;
              ldap_base_dn = config.toh.capabilities.ldap.baseDistinguishedName;
              # NOTE: it says DN but LLDAP actually expects just a username
              ldap_user_dn = adminName;
              ldap_user_email = "${adminName}@${config.toh.capabilities.email.domain}";
              http_host = config.toh.meta.network.ip;
              http_port = httpPort;
              http_url = proxyUrl;
              force_ldap_user_pass_reset = "always";
            };

            services.lldap.environment = {
              LLDAP_KEY_SEED_FILE = config.toh.meta.sops.secrets."lldap-key-seed".path;
              LLDAP_JWT_SECRET_FILE = config.toh.meta.sops.secrets."lldap-jwt-secret".path;
              LLDAP_DATABASE_URL_FILE = config.toh.capabilities.database.instances.lldap.url;
              RUST_LOG = "warn";
            };

            systemd.services.lldap = selfLib.systemd.follows [ "toh-database-online.target" ] // {
              unitConfig.StartLimitIntervalSec = 0;
              serviceConfig = {
                DynamicUser = lib.mkForce false;
                User = lib.mkForce owner;
                Group = lib.mkForce group;
                Restart = "on-failure";
                RestartSec = cfg.retrySeconds;
              };
            };

            systemd.targets.toh-ldap-online = selfLib.systemd.boundTo [ "lldap.service" ];

            toh.meta.ports.tcp.register = {
              ${builtins.toString httpPort} = "lldap-http";
              ${builtins.toString ldapPort} = "lldap-ldap";
            };

            networking.firewall.allowedTCPPorts = [
              httpPort
              ldapPort
            ];

            toh.meta.backends.lldap = {
              endpoint.http.port = "lldap-http";
              health.endpoint.http = {
                port = "lldap-http";
                path = "/health";
              };
            };

            toh.meta.backends.ldap = {
              endpoint.tcp = {
                port = "lldap-ldap";
                layer7Protocol = "ldaps";
              };
              health.endpoint.http = {
                port = "lldap-http";
                path = "/health";
              };
            };

            toh.meta.sops.secrets."lldap-jwt-secret" = {
              inherit owner group;
              mode = "0400";
            };
            toh.meta.sops.secrets."lldap-key-seed" = {
              inherit owner group;
              mode = "0400";
            };

            toh.meta.cryl.machine = [
              {
                lldap = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/lldap-jwt-secret";
                        to = "lldap-jwt-secret";
                      };
                    }
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/lldap-key-seed";
                        to = "lldap-key-seed";
                      };
                    }
                  ];
                };
              }
            ];

            toh.meta.cryl.cluster = [
              {
                lldap = {
                  generations = [
                    {
                      generator = "key";
                      arguments = {
                        name = "lldap-jwt-secret";
                      };
                    }
                    {
                      generator = "key";
                      arguments = {
                        name = "lldap-key-seed";
                      };
                    }
                  ];
                };
              }
            ];

            systemd.services.lldap-create-schema = {
              description = "Lightweight LDAP server (lldap) database schema creation";
              path = [ config.services.lldap.package ];
              environment = config.services.lldap.environment;
              script = ''
                exec lldap create_schema \
                  --config-file ${format.generate "lldap_config.toml" config.services.lldap.settings}
              '';
              serviceConfig = {
                StateDirectory = "lldap";
                StateDirectoryMode = "0750";
                WorkingDirectory = "%S/lldap";
                UMask = "0027";
                User = owner;
                Group = group;
                Type = "oneshot";
              };
            };

            toh.capabilities.database.apps.${name} = {
              user = owner;
              group = group;
              init.systemd.unit = "lldap-create-schema.service";
            };

            toh.services.lldap.installAdminSecret = true;

            toh.services.lldap.init = {
              enable = true;

              userSchemas = [
                {
                  name = "uidNumber";
                  attributeType = "INTEGER";
                  isList = false;
                  isEditable = true;
                  isVisible = true;
                }
                {
                  name = "gidNumber";
                  attributeType = "INTEGER";
                  isList = false;
                  isEditable = true;
                  isVisible = true;
                }
                {
                  name = "homeDirectory";
                  attributeType = "STRING";
                  isList = false;
                  isEditable = true;
                  isVisible = true;
                }
                {
                  name = "unixShell";
                  attributeType = "STRING";
                  isList = false;
                  isEditable = true;
                  isVisible = true;
                }
              ];

              groupSchemas = [
                {
                  name = "gidNumber";
                  attributeType = "INTEGER";
                  isList = false;
                  isEditable = true;
                  isVisible = true;
                }
              ];
            };
          })
        ];
      };
  };
}
