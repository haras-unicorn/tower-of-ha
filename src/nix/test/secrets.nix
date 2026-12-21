{ selfLib, inputs, ... }:

{
  self.lib.test.testModules.secrets =
    { lib, ... }:
    {
      imports = [
        inputs.cryl.testModules.default
      ];

      config = {
        cryl.enable = true;

        cryl.extraArgs = [
          "--allow-script"
        ];

        defaults =
          { config, ... }:
          let
            # NOTE: sops carries what the machine installs, by its key in
            # the file, which is also the name of the file that its steps make
            sopsKeys = lib.unique (
              builtins.map (secret: secret.key) (builtins.attrValues config.toh.meta.sops.secrets)
            );

            namesIn =
              value:
              if builtins.isString value then
                [ value ]
              else if builtins.isAttrs value then
                builtins.concatMap (name: [ name ] ++ namesIn value.${name}) (builtins.attrNames value)
              else if builtins.isList value then
                builtins.concatMap namesIn value
              else
                [ ];

            # NOTE: every string in the steps of the modules, which holds the
            # names of the files they make or bring, also in the text of a
            # script, and the age key; cryl only says that a file is missing
            # when the sops file is made, and not which one
            madeNames = [
              "age-private"
            ]
            ++ builtins.concatMap (definition: namesIn definition.steps) (
              builtins.concatLists (
                builtins.attrValues (builtins.removeAttrs config.cryl.machineSteps [ "sops" ])
              )
            );

            unmadeKeys = builtins.filter (
              key: !(builtins.any (made: lib.hasInfix key made) madeNames)
            ) sopsKeys;
          in
          {
            imports = [
              inputs.sops-nix.nixosModules.sops
            ];

            cryl.enable = true;

            assertions = [
              {
                assertion = unmadeKeys == [ ];
                message = "No step of cryl makes the file of these sops keys: ${builtins.concatStringsSep ", " unmadeKeys}";
              }
            ];

            # NOTE: after the steps of the modules, which make the files, also
            # the ones that use `mkAfter` to come after the files of their own
            # machine; keys of one priority run in alphabetical order, so
            # `mkAfter` here would run before `valkey-acl`
            cryl.machineSteps.sops = lib.mkOrder 2000 (
              inputs.cryl.lib.cryl.tests.sopsSteps (
                builtins.listToAttrs (
                  builtins.map (key: {
                    name = key;
                    value = key;
                  }) sopsKeys
                )
              )
            );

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
