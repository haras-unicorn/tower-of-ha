{
  description = "Highly opinionated, free and highly available service stack";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";

    haraspkgs.url = "github:haras-unicorn/haraspkgs/v2.0.0";
    haraspkgs.inputs.nixpkgs.follows = "nixpkgs";

    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";

    cryl.url = "github:haras-unicorn/cryl/refs/tags/v0.5.0";
    cryl.inputs.nixpkgs.follows = "nixpkgs";
    cryl.inputs.sops-nix.follows = "sops-nix";
    cryl.inputs.haraspkgs.follows = "haraspkgs";
  };

  outputs =
    { haraspkgs, ... }@inputs:
    haraspkgs.lib.makeFlake {
      inherit inputs;
      modules = [ ./src/nix ];
    };

  nixConfig = {
    extra-substituters = [
      "https://haras.cachix.org"
    ];
    extra-trusted-public-keys = [
      "haras.cachix.org-1:/HIo1JYqOIH1Nwk1EGXhuPPvDW0WekxIbY5CiXUZbYw="
    ];
  };
}
