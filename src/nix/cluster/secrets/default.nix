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
          }) (builtins.attrValues config.toh.meta.sops.secrets)
        );
      in
      {
        config = lib.mkIf config.toh.meta.cluster.enable {
          toh.programs.cli.parts.cluster-secrets = lib.mkMerge [
            selfLib.programs.cli.parts.cluster-secrets
            {
              runtimeInputs = [
                inputs.cryl.packages.${pkgs.stdenv.hostPlatform.system}.cryl
                config.nix.package
                pkgs.git
              ];
            }
          ];

          # NOTE: the core of the CLI reads the secrets that sops installed
          # from here, when the tests have it read them from sops
          toh.programs.cli.environment.TOH_CLI_SOPS = builtins.toJSON sopsPaths;
        };
      };
  };
}
