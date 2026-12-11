{ selfLib, ... }:

# NOTE: the client logs in to every server as the user of the cluster, with
# nothing but `ssh` and what the capability set up on its machine, and runs a
# command there

{
  self.lib.test.testModules.contracts-shell =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.contracts.shell;

      clientMachine = machines.client;
      user = clientMachine.toh.meta.user.user;
      shell = clientMachine.toh.capabilities.shell;

      nameOf =
        ip:
        builtins.head (
          builtins.filter (name: machines.${name}.toh.meta.network.ip == ip) (builtins.attrNames machines)
        );

      login =
        ip:
        let
          command = "ssh -o BatchMode=yes -p ${builtins.toString shell.port} ${user}@${ip} hostname";
        in
        ''
          client.wait_until_succeeds(
            "su - ${user} -c '${command}' | grep -x ${nameOf ip}",
            timeout=WAIT_STACK,
          )
        '';
    in
    {
      options.toh.test.contracts.shell = selfLib.test.contract.options "shell";

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          (selfLib.test.contract.base {
            inherit cfg;
            kind = config.toh.test.kind;
            names = { };
            client = {
              toh.programs.cli.enable = true;
              toh.capabilities.shell.client = true;
            };
          })
          {
            toh.test.commands.suffix = ''
              assert len(${builtins.toJSON shell.servers}) == ${builtins.toString cfg.servers}

              ${lib.concatMapStringsSep "\n" login shell.servers}

              client.wait_until_succeeds(
                "su - ${user} -c 'toh shell command --machine server1 hostname'"
                " | grep -x server1",
                timeout=WAIT_UP,
              )
            '';
          }
        ]
      );
    };
}
