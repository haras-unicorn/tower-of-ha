{ selfLib, ... }:

{
  self.nixosModules.services-authelia = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.authelia;
        instanceCfg = config.services.authelia.instances.authelia;

        format = pkgs.formats.yaml { };

        proxyUrl = selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.authelia.endpoint { };
        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.authelia.endpoint;

        port = cfg.port;

        name = "authelia";
        owner = name;
        group = name;

        ldapConfig = config.toh.capabilities.ldap;

        dbConfig = config.toh.capabilities.database;
        dbName =
          if dbConfig.protocol == "postgresql" then
            "postgres"
          else if dbConfig.protocol == "mysql" then
            "mysql"
          else if dbConfig.protocol == "sqlite" then
            "local"
          else
            builtins.throw "Unsupported Authelia database";
        dbInstance = config.toh.capabilities.database.instances.${name};

        kvConfig = config.toh.capabilities.kv;
        kvName = if kvConfig.protocol == "redis" then "redis" else "redis";
        kvInstance = config.toh.capabilities.kv.instances.${name};

        emailConfig = config.toh.capabilities.email;
        emailInstance = config.toh.capabilities.email.emails.${name};

        trust = "/run/authelia/trust";
      in
      {
        imports = [ (selfLib.implementing.follow "oidc" "authelia") ];

        options.toh.services = {
          authelia = {
            enable = lib.mkEnableOption "Authelia";

            port = lib.mkOption {
              type = lib.types.port;
              default = 9091;
              description = "Port of Authelia.";
            };
          };
        };

        config = lib.mkMerge [
          (lib.mkIf (selfLib.implementing.provides config "oidc" "authelia") {
            toh.capabilities.oidc = {
              issuer = proxyUrl;
              baseUrl = proxyUrl;
            };
          })
          (lib.mkIf cfg.enable {
            environment.systemPackages = [
              instanceCfg.package
            ];

            services.authelia.instances.authelia = {
              enable = true;
              user = owner;
              group = group;

              # NOTE: Authelia takes the keys of its OpenID Connect provider only
              # inside its config, so this config reads them from the secret
              # files with the template filter of Authelia, see
              # https://www.authelia.com/configuration/identity-providers/openid-connect/provider/#key;
              # the algorithm of the EC key is ES384 because the key is P-384,
              # and go-jose refuses ES256 for it
              settingsFiles = [
                (pkgs.writeText "authelia-config-jwks.yaml" ''
                  identity_providers:
                    oidc:
                      jwks:
                        - algorithm: RS256
                          key: |
                  {{ secret "${config.toh.meta.sops.secrets."authelia-jwks-rsa-key".path}" | indent 10 }}
                          certificate_chain: |
                  {{ secret "${
                    config.toh.meta.sops.secrets."authelia-jwks-rsa-certificate-chain".path
                  }" | indent 10 }}
                        - algorithm: ES384
                          key: |
                  {{ secret "${config.toh.meta.sops.secrets."authelia-jwks-key".path}" | indent 10 }}
                          certificate_chain: |
                  {{ secret "${config.toh.meta.sops.secrets."authelia-jwks-certificate-chain".path}" | indent 10 }}
                '')
                (pkgs.writeText "authelia-config-database.yaml" ''
                  storage:
                    ${dbName}:
                      address: 'tcp://${dbConfig.host}:${builtins.toString dbConfig.port}'
                      database: '${name}'
                      username: '${name}'
                      password: {{ secret "${dbInstance.password}" }}
                      tls:
                        private_key: |
                  {{ secret "${dbInstance.ssl.key}" | indent 8 }}
                        certificate_chain: |
                  {{ secret "${dbInstance.ssl.crt}" | indent 8 }}
                '')
                (pkgs.writeText "authelia-config-session.yaml" ''
                  session:
                    ${kvName}:
                      host: '${kvConfig.host}'
                      port: ${builtins.toString kvConfig.port}
                      username: '${name}'
                      password: {{ secret "${kvInstance.password}" }}
                      database_index: ${builtins.toString kvInstance.database}
                      tls:
                        private_key: |
                  {{ secret "${kvInstance.ssl.key}" | indent 8 }}
                        certificate_chain: |
                  {{ secret "${kvInstance.ssl.crt}" | indent 8 }}
                '')
                (pkgs.writeText "authelia-config-notifications.yaml" ''
                  notifier:
                    disable_startup_check: true
                    smtp:
                      address: "smtp://${emailConfig.domain}:25"
                      username: '${name}'
                      password: {{ secret "${emailInstance.password}" }}
                      sender: 'Auth <${emailInstance.address}>'
                      startup_check_address: '${emailConfig.admin}'
                '')
              ];

              settings = {
                certificates_directory = trust;

                theme = "auto";
                default_2fa_method = "totp";

                server = {
                  address = "tcp://${config.toh.meta.network.ip}:${builtins.toString port}";
                };

                log = {
                  level = "info";
                  format = "text";
                };

                authentication_backend = {
                  ldap = {
                    implementation = "custom";
                    address = ldapConfig.url;
                    base_dn = ldapConfig.baseDistinguishedName;
                    user = ldapConfig.users.authelia.dn;
                    users_filter =
                      let
                        usernameFilter = lib.optionalString (
                          ldapConfig.usernameAttribute != null
                        ) "({username_attribute}={input})";
                        mailFilter = lib.optionalString (ldapConfig.mailAttribute != null) "({mail_attribute}={input})";
                      in
                      "(&(|${usernameFilter}${mailFilter})(objectClass=${ldapConfig.userObjectClass}))";
                    groups_filter =
                      let
                        groupMemberFilter = lib.optionalString (
                          ldapConfig.groupMemberAttribute != null
                        ) "(${ldapConfig.groupMemberAttribute}={dn})";
                      in
                      "(&(|${groupMemberFilter})(objectClass=${ldapConfig.groupObjectClass}))";
                  }
                  // lib.optionalAttrs (ldapConfig.additionalUsersDn != null) {
                    additional_users_dn = ldapConfig.additionalUsersDn;
                  }
                  // lib.optionalAttrs (ldapConfig.additionalGroupsDn != null) {
                    additional_groups_dn = ldapConfig.additionalGroupsDn;
                  }
                  // {
                    attributes = lib.filterAttrs (_: value: value != null) {
                      username = ldapConfig.usernameAttribute;
                      display_name = ldapConfig.displayNameAttribute;
                      mail = ldapConfig.mailAttribute;
                      member_of = ldapConfig.memberOfAttribute;
                      group_name = ldapConfig.groupNameAttribute;
                    };
                  };
                };

                session = {
                  # NOTE: Authelia refuses a top-level domain here, so the
                  # service domain has to be below one
                  cookies = [
                    {
                      domain = config.toh.meta.domains.service;
                      authelia_url = proxyUrl;
                    }
                  ];
                };

                access_control = {
                  default_policy = "deny";
                  rules = [
                    {
                      domain = config.toh.meta.domains.topLevel;
                      policy = "one_factor";
                    }
                  ];
                };
              };

              secrets.manual = true;

              environmentVariables = {
                # NOTE: the template filter that the config of the keys above
                # needs
                X_AUTHELIA_CONFIG_FILTERS = "template";
                AUTHELIA_AUTHENTICATION_BACKEND_LDAP_PASSWORD_FILE = ldapConfig.users.authelia.password;
                AUTHELIA_IDENTITY_VALIDATION_RESET_PASSWORD_JWT_SECRET_FILE =
                  config.toh.meta.sops.secrets."authelia-jwt-secret".path;
                AUTHELIA_STORAGE_ENCRYPTION_KEY_FILE =
                  config.toh.meta.sops.secrets."authelia-storage-encryption-key".path;
                AUTHELIA_SESSION_SECRET_FILE = config.toh.meta.sops.secrets."authelia-session-secret".path;
                AUTHELIA_IDENTITY_PROVIDERS_OIDC_HMAC_SECRET_FILE =
                  config.toh.meta.sops.secrets."authelia-oidc-hmac-secret".path;
              };
            };

            users.groups.${group} = { };
            users.users.${owner} = {
              group = group;
              isSystemUser = true;
            };

            systemd.tmpfiles.rules = [
              "d ${trust} 0755 authelia authelia -"
            ];

            systemd.services."authelia-authelia" = {
              preStart = ''
                ln -sf "${dbInstance.ssl.ca}" "${trust}/storage.crt"
              '';
              serviceConfig = {
                DynamicUser = lib.mkForce false;
                User = lib.mkForce owner;
                Group = lib.mkForce group;
              };
            }
            // selfLib.systemd.follows [
              "toh-database-online.target"
              "toh-ldap-online.target"
            ];

            systemd.targets.toh-oidc-online = selfLib.systemd.boundTo [ "authelia-authelia.service" ];

            toh.meta.ports.tcp.register.${builtins.toString port} = "authelia";

            networking.firewall.allowedTCPPorts = [ port ];

            toh.meta.sops.secrets."authelia-jwt-secret" = {
              inherit owner group;
              mode = "0400";
            };
            toh.meta.sops.secrets."authelia-session-secret" = {
              inherit owner group;
              mode = "0400";
            };
            toh.meta.sops.secrets."authelia-storage-encryption-key" = {
              inherit owner group;
              mode = "0400";
            };
            toh.meta.sops.secrets."authelia-oidc-hmac-secret" = {
              inherit owner group;
              mode = "0400";
            };
            toh.meta.sops.secrets."authelia-jwks-key" = {
              inherit owner group;
              mode = "0400";
            };
            toh.meta.sops.secrets."authelia-jwks-certificate-chain" = {
              inherit owner group;
              mode = "0400";
            };
            toh.meta.sops.secrets."authelia-jwks-rsa-key" = {
              inherit owner group;
              mode = "0400";
            };
            toh.meta.sops.secrets."authelia-jwks-rsa-certificate-chain" = {
              inherit owner group;
              mode = "0400";
            };

            cryl.machineSteps.authelia = [
              (selfLib.cryl.fromRun {
                "authelia-jwt-secret" = "authelia-jwt-secret";
                "authelia-session-secret" = "authelia-session-secret";
                "authelia-storage-encryption-key" = "authelia-storage-encryption-key";
                "authelia-oidc-hmac-secret" = "authelia-oidc-hmac-secret";
                "authelia-jwks-key" = "authelia-jwks-private";
                "authelia-jwks-certificate-chain" = "authelia-jwks-certificate-chain";
                "authelia-jwks-rsa-key" = "authelia-jwks-rsa-private";
                "authelia-jwks-rsa-certificate-chain" = "authelia-jwks-rsa-public";
              })
            ];

            cryl.runSteps.authelia = lib.mkBefore [
              {
                step = "key";
                name = "authelia-jwt-secret";
                characters = 64;
              }
              {
                step = "key";
                name = "authelia-session-secret";
                characters = 64;
              }
              {
                step = "key";
                name = "authelia-storage-encryption-key";
                characters = 64;
              }
              {
                step = "key";
                name = "authelia-oidc-hmac-secret";
                characters = 64;
              }
              # NOTE: classical, because Authelia signs with the key and does
              # not know ML-DSA; no address of the
              # machine in the names, because the steps of a key of the run
              # have to be the same on every machine that gives it
              (selfLib.programs.pki.tlsLeaf {
                name = "authelia-jwks";
                commonName = "authelia";
                sans = [
                  proxyAttrs.host
                  "localhost"
                  "127.0.0.1"
                ];
                inCluster = true;
                algorithm = selfLib.programs.pki.algorithms.classical;
              })
              {
                step = "mustache";
                name = "authelia-jwks-certificate-chain";
                listing = {
                  type = "map";
                  value = {
                    LEAF = "authelia-jwks-public";
                    CA = "openssl-ca-public";
                  };
                };
                template = "{{{LEAF}}}{{{CA}}}";
              }
              {
                step = "tls-root";
                algorithm = "rsa";
                common_name = "authelia";
                organization = "ToH";
                config = "authelia-jwks-rsa-config";
                private = "authelia-jwks-rsa-private";
                public = "authelia-jwks-rsa-public";
              }
            ];

            toh.meta.backends.authelia = {
              endpoint.http.port = "authelia";
              health.endpoint.http = {
                port = "authelia";
                path = "/api/health";
              };
            };

            toh.capabilities.ldap.apps.${name} = {
              user = owner;
              group = group;
              permissions = [ selfLib.capabilities.ldap.permissions.passwordChange ];
            };

            toh.capabilities.email.apps.${name} = {
              user = owner;
              group = group;
            };

            toh.capabilities.kv.databases.register.${builtins.toString port} = name;

            toh.capabilities.kv.apps.${name} = {
              user = owner;
              group = group;
              database = name;
              permissions = [
                selfLib.capabilities.kv.permissions.read
                selfLib.capabilities.kv.permissions.write
                selfLib.capabilities.kv.permissions.connection
                selfLib.capabilities.kv.permissions.keyspace
              ];
            };

            systemd.services.authelia-authelia-storage-migration =
              let
                config = builtins.concatStringsSep "," (
                  [ (format.generate "authelia-config.yml" instanceCfg.settings) ] ++ instanceCfg.settingsFiles
                );
              in
              {
                description = "Authelia authentication and authorization server storage migration";
                path = [ instanceCfg.package ];
                environment = instanceCfg.environmentVariables;
                preStart = ''
                  authelia validate-config --config=${config}
                  ln -sf "${dbInstance.ssl.ca}" "${trust}/storage.crt"
                '';
                script = ''
                  authelia storage migrate up --config=${config}
                '';
                serviceConfig = {
                  User = owner;
                  Group = group;
                  Type = "oneshot";
                };
              };

            toh.capabilities.database.apps.${name} = {
              user = owner;
              group = group;
              init.systemd.unit = "authelia-authelia-storage-migration.service";
            };
          })
        ];
      };
  };
}
