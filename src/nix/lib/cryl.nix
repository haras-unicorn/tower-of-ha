{ ... }:

let
  /**
    The step of a machine that brings files of the run it is in, the ones its
    cluster makes in `runSteps`, into its own working directory, where the
    steps after it, and the SOPS file, find them: an attrset of the name each
    file gets here, to its name in the run.
  */
  fromRun = files: {
    step = "copy";
    direction = "import";
    path = "..";
    listing = {
      type = "map";
      value = files;
    };
  };
in
{
  self.lib.cryl = {
    inherit fromRun;
  };

  self.unitTests.cryl.test-from-run = {
    expr = fromRun {
      "openssl-ca-public" = "openssl-ca-public";
    };
    expected = {
      step = "copy";
      direction = "import";
      path = "..";
      listing = {
        type = "map";
        value = {
          "openssl-ca-public" = "openssl-ca-public";
        };
      };
    };
  };
}
