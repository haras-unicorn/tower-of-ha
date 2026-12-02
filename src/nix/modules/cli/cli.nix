{
  self.nixosModules.programs-cli-cli = {
    flake = true;
    value =
      {
        config,
        pkgs,
        ...
      }:
      let
        machines = builtins.mapAttrs (
          _: machine:
          let
            attrs = builtins.removeAttrs machine [ "config" ];
          in
          attrs
          // {
            meta = builtins.mapAttrs (
              _: value:
              let
                eval = builtins.tryEval (builtins.deepSeq value value);
              in
              if eval.success then eval.value else null
            ) attrs.meta;
          }
        ) config.toh.meta.cluster.machines;

        cluster = {
          inherit machines;
          machineList = builtins.attrValues machines;
        };

        ageKeyPathsPerMachine = builtins.mapAttrs (
          _: machine: machine.meta.secrets.files.age
        ) config.toh.meta.cluster.machines;
      in
      {
        toh.programs.cli.parts.nixos = {
          runtimeInputs = [
            pkgs.gum
            pkgs.openbao
            pkgs.tohPackages.flake-root
            pkgs.openssh
          ];
          textDir = ./.;
          textVariables = builtins.mapAttrs (_: builtins.toJSON) {
            TOH_SOURCE = config.toh.meta.source;
            TOH_CLUSTER = cluster;
            TOH_SECRETS = config.toh.meta.secrets;
            TOH_AGE_KEY_PATHS_PER_MACHINE = ageKeyPathsPerMachine;
          };
        };
      };
  };
}
