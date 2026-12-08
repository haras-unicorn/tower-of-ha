{ inputs, ... }:

{
  self.nixpkgs.overlays = [ inputs.haraspkgs.overlays.default ];

  # NOTE: haraspkgs puts its overlays only into the package set of the flake,
  # so the machines get the ones their modules use here
  self.nixosModules.nixpkgs = {
    flake = true;
    value = {
      nixpkgs.overlays = [
        inputs.haraspkgs.overlays.flake-root
        inputs.haraspkgs.overlays.mustache
        inputs.haraspkgs.overlays.nushell
      ];
    };
  };
}
