{ selfLib, ... }:

{
  # NOTE: a dry run on one machine, which reads the secrets the commands need
  # and plans their changes; building, copying and switching for real waits
  # for the workflow tests of step 13
  self.nixosTests.services-cli-deploy = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    containers.machine = {
      toh.programs.cli.enable = true;
      toh.capabilities.shell.enable = true;
    };
    toh.test.commands.suffix = ''
      machine.wait_for_unit("toh-user-password.service", timeout=WAIT_UNIT)
      machine.succeed("id -nG test | grep -w wheel")
      machine.succeed("passwd --status test | grep -w P")
      machine.succeed(
        "nix --extra-experimental-features nix-command"
        " config show trusted-public-keys | grep -F toh-deploy:"
      )
      # NOTE: a dry run shows every change it skips as the output dry-run
      machine.succeed(
        "toh json dry-run deploy --machine machine"
        """ | jq -se 'map(select(.tag == "dry-run")) | length == 5'"""
      )
      machine.succeed(
        "toh json dry-run install --machine machine"
        """ | jq -se 'map(select(.tag == "dry-run")) | length == 3'"""
      )
    '';
  };
}
