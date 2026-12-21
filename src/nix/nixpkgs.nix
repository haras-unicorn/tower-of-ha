{ inputs, ... }:

{
  systems = [
    "x86_64-linux"
    "aarch64-linux"
  ];

  self.overlays.namespace = "tohPackages";

  # NOTE: haraspkgs puts its overlays only into the package set of the flake,
  # so the machines get the ones their modules use here
  self.nixosModules.nixpkgs = {
    flake = true;
    value = {
      nixpkgs.overlays = [
        inputs.haraspkgs.overlays.default
      ];
    };
  };
}
