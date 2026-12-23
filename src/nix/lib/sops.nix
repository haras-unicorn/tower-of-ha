{ lib, selfLib, ... }:

{
  self.lib.sops = {
    /**
      The modes of the files that sops-nix installs, which the modules give
      `sops.secrets` instead of spelling them out: `private` only the owner
      reads, `group` its group too, `privateWritable` the owner also writes,
      for programs that refuse a key they cannot write, and `public` everyone
      reads, like a certificate, which sops carries because cryl makes it
      together with its private key.
    */
    modes = {
      private = "0400";
      group = "0440";
      privateWritable = "0600";
      public = "0644";
    };

    /**
      Whether everyone on the machine may read the file of a secret or a
      template of sops-nix, from its mode: a public file, like a
      certificate, is no secret, so the checks of the secrets leave it out.
    */
    isPublic =
      secret:
      builtins.elem (lib.last (lib.stringToCharacters secret.mode)) [
        "4"
        "5"
        "6"
        "7"
      ];
  };

  self.unitTests.sops = {
    test-public-mode-is-public = {
      expr = selfLib.sops.isPublic { mode = selfLib.sops.modes.public; };
      expected = true;
    };

    test-private-modes-are-not-public = {
      expr = builtins.map (mode: selfLib.sops.isPublic { inherit mode; }) [
        selfLib.sops.modes.private
        selfLib.sops.modes.group
        selfLib.sops.modes.privateWritable
      ];
      expected = [
        false
        false
        false
      ];
    };
  };
}
