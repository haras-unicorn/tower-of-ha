{ inputs, selfLib, ... }:

{
  self.lib.programs.cli.parts.cluster-secrets = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.cluster-secrets = ./preview.toml;

  self.nixosModules.cluster-secrets = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        sopsPaths = builtins.listToAttrs (
          builtins.map (secret: {
            name = secret.key;
            value = secret.path;
          }) (builtins.attrValues config.sops.secrets)
        );
      in
      {
        # NOTE: every module sets the secrets of its services in
        # `sops.secrets`, whether the machine is in a cluster or not, so
        # sops-nix is always there
        imports = [
          inputs.sops-nix.nixosModules.sops
        ];

        config = lib.mkIf config.toh.meta.cluster.enable {
          toh.programs.cli.parts.cluster-secrets = lib.mkMerge [
            selfLib.programs.cli.parts.cluster-secrets
            {
              runtimeInputs = [
                pkgs.crylPackages.cryl
                config.nix.package
                pkgs.git
              ];
            }
          ];

          # NOTE: the core of the CLI reads the secrets that sops installed
          # from here, when the tests have it read them from sops
          toh.programs.cli.environment.TOH_CLI_SOPS = builtins.toJSON sopsPaths;

          # NOTE: the secret store puts the age key here and shreds it after
          # sops used it, and keeps its own files, like its token, next to it
          sops.age.keyFile = lib.mkDefault "/var/lib/toh/secrets/age.txt";

          # NOTE: the services wait for their secrets through systemd, on
          # `toh-secrets-initialized.target`, and not through the activation
          # of the system
          sops.useSystemdActivation = true;

          systemd.services.build-ca-bundle-and-p11-kit-trust = lib.mkIf config.toh.programs.pki.installCa (
            selfLib.systemd.dependsOn [ "sops-install-secrets.service" ]
          );

          systemd.targets.toh-secrets-initialized = lib.mkMerge [
            (selfLib.systemd.boundTo [ "sops-install-secrets.service" ])
            (lib.mkIf config.toh.programs.pki.installCa (
              selfLib.systemd.boundTo [ "build-ca-bundle-and-p11-kit-trust.service" ]
            ))
          ];
        };
      };
  };
}
