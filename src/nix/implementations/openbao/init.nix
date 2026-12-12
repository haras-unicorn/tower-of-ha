{ selfLib, ... }:

{
  self.nixosModules.services-openbao-init = {
    flake = true;
    value =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.openbao;

        user = selfLib.services.openbao.user;
        group = selfLib.services.openbao.group;

        mountKey = config.toh.capabilities.secrets.keys.mount;
        machinesKey = config.toh.capabilities.secrets.keys.machines;
        rootKey = config.toh.capabilities.secrets.keys.root;

        machineAclTemplate = pkgs.writeText "openbao-machine-acl-template" ''
          path "${mountKey}/data/${machinesKey}/{{identity.entity.aliases.<USERPASS_ACCESSOR>.name}}" {
            capabilities = ["create", "update", "patch", "read", "delete"]
          }

          path "${mountKey}/metadata/${machinesKey}/{{identity.entity.aliases.<USERPASS_ACCESSOR>.name}}" {
            capabilities = ["list"]
          }

          path "auth/token/create" {
            capabilities = ["sudo", "create", "read", "update", "delete"]
          }
        '';

        adminAcl = pkgs.writeText "openbao-admin-acl" ''
          path "identity/*"
          {
            capabilities = ["create", "read", "update", "delete", "list", "sudo"]
          }

          path "auth/*"
          {
            capabilities = ["create", "read", "update", "delete", "list", "sudo"]
          }

          path "sys/auth"
          {
            capabilities = ["read"]
          }

          path "sys/auth/*"
          {
            capabilities = ["create", "read", "update", "delete", "sudo"]
          }

          path "sys/policies/acl"
          {
            capabilities = ["read","list"]
          }

          path "sys/policies/acl/*"
          {
            capabilities = ["create", "read", "update", "delete", "list", "sudo"]
          }

          path "${mountKey}/*"
          {
            capabilities = ["create", "read", "update", "delete", "list", "sudo"]
          }
        '';

        ldap = config.toh.capabilities.ldap;

        ldapLogin = {
          inherit (ldap) url usernameAttribute groupNameAttribute;
          inherit (cfg.ldap) group tokenTtl tokenMaxTtl;
          bindDn = ldap.users.openbao.dn;
          bindPasswordPath = ldap.users.openbao.password;
          certificatePath = config.toh.meta.sops.secrets."openssl-ca-public".path;
          usersDn = "${ldap.additionalUsersDn},${ldap.baseDistinguishedName}";
          groupsDn = "${ldap.additionalGroupsDn},${ldap.baseDistinguishedName}";
          groupFilter = "(&(objectClass=${ldap.groupObjectClass})(${ldap.groupMemberAttribute}={{.UserDN}}))";
        };

        openbaoInit = selfLib.nushell.makeApplication pkgs {
          name = "openbao-init";
          runtimeInputs = [
            pkgs.openbao
            pkgs.sops
          ];
          textFile = ./init.nu;
          textVariables = {
            TOH_OPENBAO_KEYS_MOUNT = mountKey;
            TOH_OPENBAO_MACHINES_KEY = machinesKey;
            TOH_OPENBAO_ROOT_KEY = rootKey;
            TOH_OPENBAO_AGE_KEY_PATH =
              config.toh.meta.sops.secrets.${config.toh.capabilities.secrets.keys.age}.path;
            TOH_OPENBAO_ROOT_FAIL_PATH = config.toh.capabilities.secrets.files.root;
            TOH_OPENBAO_SOPS_FILE = config.toh.capabilities.secrets.files.sops;
            TOH_OPENBAO_MACHINE_ACL_TEMPLATE_FILE = builtins.toString machineAclTemplate;
            TOH_OPENBAO_ADMIN_ACL_FILE = builtins.toString adminAcl;
            TOH_OPENBAO_ADDRESS =
              selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.secrets-init.endpoint
                { };
            TOH_OPENBAO_MACHINE_NAME = config.toh.meta.machine.name;
            TOH_OPENBAO_MACHINE_PASSWORDS = builtins.toJSON (
              builtins.listToAttrs (
                builtins.map (machine: {
                  name = machine.name;
                  value = builtins.toString config.toh.meta.sops.secrets."openbao-machine-${machine.name}-pass".path;
                }) config.toh.meta.cluster.machineList
              )
            );
            TOH_OPENBAO_ADMIN_PASSWORD = config.toh.meta.sops.secrets."openbao-admin-pass".path;
            TOH_OPENBAO_LDAP = builtins.toJSON (if cfg.ldap.enable then ldapLogin else null);
            TOH_OPENBAO_RETRIES = builtins.toJSON config.toh.services.openbao.retries;
          };
        };
      in
      {
        options.toh.services = {
          openbao = {
            init = {
              enable = lib.mkEnableOption "Openbao initialization" // {
                default = cfg.enable;
              };
            };
          };
        };

        config = lib.mkIf cfg.init.enable {
          systemd.services.openbao-initialization = {
            description = "ToH OpenBao initialization";
            wantedBy = [ "multi-user.target" ];
            requires = [
              "toh-secrets-initialized.target"
              "openbao.service"
            ];
            after = [
              "toh-secrets-initialized.target"
              "openbao.service"
            ];
            path = [ openbaoInit ];
            script = "openbao-init";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              TimeoutStartSec = "infinity";
              Restart = "on-failure";
            };
          };

          toh.meta.sops.secrets = lib.mkMerge (
            [
              {
                "openbao-admin-pass" = {
                  owner = user;
                  group = group;
                  mode = "0400";
                };
              }
            ]
            ++ builtins.map (machine: {
              "openbao-machine-${machine.name}-pass" = {
                owner = user;
                group = group;
                mode = "0400";
              };
            }) config.toh.meta.cluster.machineList
          );

          toh.meta.cryl.machine =
            builtins.map (machine: {
              "openbao-${machine.name}-password" = {
                generations = [
                  {
                    generator = "copy";
                    arguments = {
                      from = "cluster/openbao-machine-${machine.name}-pass";
                      to = "openbao-machine-${machine.name}-pass";
                    };
                  }
                ];
              };
            }) config.toh.meta.cluster.machineList
            ++ [
              {
                openbao-admin = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/openbao-admin-pass";
                        to = "openbao-admin-pass";
                      };
                    }
                  ];
                };
              }
            ];

          toh.meta.cryl.cluster =
            builtins.map (machine: {
              "openbao-${machine.name}-password" = {
                generations = [
                  {
                    generator = "key";
                    arguments = {
                      name = "openbao-machine-${machine.name}-pass";
                    };
                  }
                ];
              };
            }) config.toh.meta.cluster.machineList
            ++ [
              {
                openbao-admin = {
                  generations = [
                    {
                      generator = "key";
                      arguments = {
                        name = "openbao-admin-pass";
                      };
                    }
                  ];
                };
              }
            ];

          toh.services.openbao.createUserGroup = true;
        };
      };
  };
}
