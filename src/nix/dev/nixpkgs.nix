{ inputs, ... }:

{
  systems = [
    "x86_64-linux"
    "aarch64-linux"
  ];

  self.overlays.namespace = "tohPackages";

  # NOTE: the packages of other flakes come from their overlays, like
  # `pkgs.crylPackages.cryl`, so that they are built from the nixpkgs of the
  # flake and the machines
  self.nixpkgs.overlays = [
    inputs.cryl.overlays.default
  ];

  # NOTE: haraspkgs puts its overlays only into the package set of the flake,
  # so the machines get the ones their modules use here; the one of cryl
  # needs the one of haraspkgs, so it comes after it
  self.nixosModules.nixpkgs = {
    flake = true;
    value = {
      nixpkgs.overlays = [
        inputs.haraspkgs.overlays.default
        inputs.cryl.overlays.default
      ];
    };
  };
}
