{ selfLib, ... }:

{
  self.nixosModules.programs-cli-cli = {
    flake = true;
    value =
      {
        config,
        lib,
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
              name: value:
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
        toh.overlays.cli-nixos = selfLib.cli.makeOverlay {
          deps = [ "flake-root" ];
          extraRuntimeInputs = pkgs: [
            pkgs.gum
            pkgs.openbao
            pkgs.tohPackages.flake-root
            pkgs.openssh
          ];
          extraTextDir = ./.;
          extraTextVariables = builtins.mapAttrs (_: builtins.toJSON) {
            TOH_SOURCE = config.toh.meta.source;
            TOH_CLUSTER = cluster;
            TOH_SECRETS = config.toh.meta.secrets;
            TOH_AGE_KEY_PATHS_PER_MACHINE = ageKeyPathsPerMachine;
          };
        };
      };
  };
}
