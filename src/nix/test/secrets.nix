{ selfLib, inputs, ... }:

{
  self.lib.test.testModules.secrets =
    {
      lib,
      config,
      machines,
      machineList,
      ...
    }:
    let
      testConfig = config;
    in
    {
      imports = [
        inputs.cryl.testModules.default
      ];

      options.toh.test = {
        cryl = {
          cluster = lib.mkOption {
            type = lib.types.listOf (
              lib.types.attrsOf (lib.types.submodule inputs.cryl.lib.submodules.specification)
            );
            default = [ ];
            description = ''
              Specifications in attrs for uniqueness
              that will be collected into a shared specification
              for the test cluster
            '';
          };
        };
      };

      config = {
        cryl.enable = true;

        # NOTE: cryl only looks at the VM nodes of a test, and reads them
        # through `.config`, which only VM nodes have, through a deprecated
        # nixpkgs shim; until cryl supports containers, it gets every machine
        # with `.config` pointing back at it
        cryl.nixosConfigurations = lib.mkForce (
          builtins.mapAttrs (_: machine: machine // { config = machine; }) machines
        );

        cryl.specifications.test-cluster = builtins.zipAttrsWith (_: builtins.concatLists) (
          selfLib.lists.concatUniqueAttrValues config.toh.test.cryl.cluster
          ++ [
            {
              exports = [
                {
                  exporter = "copy";
                  arguments = {
                    to = selfLib.capabilities.secrets.directories.external;
                    listing.type = "flat";
                  };
                }
              ];
            }
          ]
        );

        cryl.specifications.node-cluster = builtins.zipAttrsWith (_: builtins.concatLists) (
          [
            {
              imports = [
                {
                  importer = "working-directory";
                  arguments = {
                    path = "external";
                  };
                }
                {
                  importer = "copy";
                  arguments = {
                    from = selfLib.capabilities.secrets.directories.external;
                    listing.type = "flat";
                  };
                }
                {
                  importer = "working-directory";
                  arguments = {
                    path = "..";
                  };
                }
              ];
            }
          ]
          ++ selfLib.lists.concatUniqueAttrValues (
            builtins.concatMap (node: node.toh.meta.cryl.cluster) machineList
          )
          ++ [
            {
              exports = [
                {
                  exporter = "copy";
                  arguments = {
                    to = selfLib.capabilities.secrets.directories.cluster;
                    listing.type = "flat";
                  };
                }
              ];
            }
          ]
        );

        cryl.extraArgs = [
          "--allow-script"
        ];
        cryl.sops.specifications = [
          "test-cluster"
          "node-cluster"
          "default"
        ];

        defaults =
          { config, ... }:
          {
            imports = [
              inputs.sops-nix.nixosModules.sops
            ];

            cryl.enable = true;
            cryl.specification = builtins.zipAttrsWith (_: builtins.concatLists) (
              [
                {
                  imports = [
                    {
                      importer = "working-directory";
                      arguments = {
                        path = "external";
                      };
                    }
                    {
                      importer = "copy";
                      arguments = {
                        from = selfLib.capabilities.secrets.directories.external;
                        listing.type = "flat";
                      };
                    }
                    {
                      importer = "working-directory";
                      arguments = {
                        path = "../cluster";
                      };
                    }
                    {
                      importer = "copy";
                      arguments = {
                        from = selfLib.capabilities.secrets.directories.cluster;
                        listing.type = "flat";
                      };
                    }
                    {
                      importer = "working-directory";
                      arguments = {
                        path = "..";
                      };
                    }
                  ];
                }
              ]
              ++ selfLib.lists.concatUniqueAttrValues config.toh.meta.cryl.machine
              ++ [
                {
                  exports = [
                    {
                      exporter = "copy";
                      arguments = {
                        to = "${selfLib.capabilities.secrets.directories.machines}/${config.toh.meta.machine.name}";
                        listing.type = "flat";
                      };
                    }
                    {
                      exporter = "working-directory";
                      arguments = {
                        path = "cluster";
                      };
                    }
                    {
                      exporter = "copy";
                      arguments = {
                        to = selfLib.capabilities.secrets.directories.cluster;
                        listing.type = "flat";
                      };
                    }
                    {
                      exporter = "working-directory";
                      arguments = {
                        path = "..";
                      };
                    }
                  ];
                }
              ]
            );
            cryl.sops.secrets.flat = null;

            sops.useSystemdActivation = true;
            sops.secrets = builtins.mapAttrs (
              _: secret: builtins.removeAttrs secret [ "public" ]
            ) config.toh.meta.sops.secrets;

            toh.meta.sops.secrets.${config.toh.capabilities.secrets.keys.age} = {
              owner = "root";
              group = "root";
              mode = "0400";
            };

            systemd.services.sops-install-secrets = lib.mkIf config.toh.services.openbao.secrets.enable (
              selfLib.systemd.dependsOn [ "openbao-age-key-fetch.service" ]
            );

            systemd.services.openbao-age-key-shred = lib.mkIf config.toh.services.openbao.secrets.enable {
              wantedBy = [ "sops-install-secrets.service" ];
              after = [ "sops-install-secrets.service" ];
            };

            systemd.services.build-ca-bundle-and-p11-kit-trust = lib.mkIf config.toh.programs.pki.installCa (
              selfLib.systemd.dependsOn [ "sops-install-secrets.service" ]
            );

            systemd.targets.toh-secrets-initialized = lib.mkMerge [
              (selfLib.systemd.boundTo [ "sops-install-secrets.service" ])
              (lib.mkIf config.toh.programs.pki.installCa (
                selfLib.systemd.boundTo [ "build-ca-bundle-and-p11-kit-trust.service" ]
              ))
              (lib.mkIf config.toh.services.openbao.secrets.enable {
                wantedBy = [
                  "openbao-age-key-fetch.service"
                  "openbao-age-key-shred.service"
                ];
                bindsTo = [
                  "openbao-age-key-fetch.service"
                  "openbao-age-key-shred.service"
                ];
                after = [
                  "openbao-age-key-fetch.service"
                ];
                before = [
                  "openbao-age-key-shred.service"
                ];
              })
            ];

            toh.capabilities.secrets.directories = {
              machines = "${testConfig.cryl.sops.package}/machines";
              cluster = "${testConfig.cryl.sops.package}/cluster";
              external = "${testConfig.cryl.sops.package}/external";
            };

            toh.capabilities.secrets.files = {
              age = config.sops.age.keyFile;
              sops = config.sops.defaultSopsFile;
              token = "${builtins.dirOf config.sops.age.keyFile}/${selfLib.capabilities.secrets.files.token}";
              response = "${builtins.dirOf config.sops.age.keyFile}/${selfLib.capabilities.secrets.files.response}";
              metadata = "${builtins.dirOf config.sops.age.keyFile}/${selfLib.capabilities.secrets.files.metadata}";
              root = "${builtins.dirOf config.sops.age.keyFile}/${selfLib.capabilities.secrets.files.root}";
            };
          };
      };
    };
}
