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
          in
          {
            imports = [
              inputs.sops-nix.nixosModules.sops
            ];

            cryl.enable = true;

            # NOTE: after the steps of the modules, which make the files
            cryl.machineSteps.sops = lib.mkAfter (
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
