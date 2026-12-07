{ config, inputs, ... }:

let
  flakeOverlays = config.self.overlays.overlays;

  namespace = config.self.overlays.namespace;

  overlaysLib = inputs.haraspkgs.lib.overlays;
in
{
  # NOTE: the machines need the packages of the flake under the same
  # namespace, and haraspkgs only puts them into the package set of the flake
  self.nixosModules.overlays-nixos = {
    flake = true;
    value = {
      nixpkgs.overlays = [
        inputs.haraspkgs.overlays.mustache
        (overlaysLib.namespaceOverlay namespace (overlaysLib.composeOverlay flakeOverlays flakeOverlays))
      ];
    };
  };
}
