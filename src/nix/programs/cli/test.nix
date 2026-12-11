{ selfLib, ... }:

{
  self.nixosTests.services-cli = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    containers.machine = {
      toh.programs.cli.enable = true;
    };
    toh.test.commands.suffix = ''
      machine.succeed("toh")
      machine.succeed("toh json dry-run version")
      machine.fail("toh yes dry-run version")
    '';
  };

  self.nixosTests.services-cli-secrets-generate = selfLib.test.makeNixosTest (
    let
      # NOTE: a flake with no inputs, because the test has no network, that
      # gives what cryl's flake module gives a deployment
      deployment = ''
        {
          outputs = _: {
            cryl = {
              sandboxed = false;
              extraArgs = [ ];
              specifications.default = {
                imports = [ ];
                generations = [
                  {
                    generator = "id";
                    arguments = { name = "id"; length = 16; };
                  }
                ];
                exports = [
                  {
                    exporter = "copy";
                    arguments = {
                      listing = { type = "map"; value.id = "id"; };
                      to = "$out";
                    };
                  }
                ];
              };
            };
          };
        }
      '';
    in
    {
      toh.test.tier = 1;
      containers.machine =
        { pkgs, ... }:
        {
          toh.programs.cli.enable = true;
          environment.systemPackages = [ pkgs.git ];
          environment.etc."toh-test/deployment/flake.nix".text = deployment;
        };
      toh.test.commands.suffix = ''
        machine.succeed(
          "mkdir /root/deployment",
          "cd /root/deployment && git init --quiet",
          "cp /etc/toh-test/deployment/flake.nix /root/deployment/flake.nix",
          "cd /root/deployment && git add flake.nix",
        )
        # NOTE: a container cannot reach the nix daemon of its host, so nix
        # evaluates the flake into a store of its own, which needs no daemon
        machine.succeed(
          "cd /root/deployment"
          " && NIX_REMOTE=/root/store toh secrets generate"
        )
        machine.succeed("test -s /root/deployment/id")
      '';
    }
  );
}
