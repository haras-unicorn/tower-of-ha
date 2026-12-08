{ selfLib, ... }:

# NOTE: two clients run the same app, whose service may run on only one
# machine at a time; the contract only looks at that service, and the clean
# shutdown of the machine that holds the lease is the release

{
  self.lib.test.testModules.contracts-leasing =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.contracts.leasing;

      kind = config.toh.test.kind;

      app = selfLib.test.contract.app;
      service = "${app}-holder";

      clientMeta = machines.client.toh.meta;
      leasing = machines.client.toh.capabilities.leasing;
      ttl = leasing.apps.${app}.ttl;

      client = {
        toh.capabilities.leasing.apps.${app}.services = [ service ];

        systemd.services.${service} = {
          description = "The service of the app of the leasing contract";
          script = "sleep infinity";
        };
      };
    in
    {
      options.toh.test.contracts.leasing = selfLib.test.contract.options "leasing";

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          (selfLib.test.contract.base {
            inherit cfg kind client;
            names.${leasing.host} = clientMeta.relays;
          })
          (selfLib.test.ofKind kind {
            other = selfLib.test.contract.clientModule client;
          })
          {
            toh.test.commands.suffix = ''
              def contract_leasing_holders():
                return [
                  machine
                  for machine in [client, other]
                  if machine.execute("systemctl is-active ${service}.service")[0] == 0
                ]

              # NOTE: 0 while the service did not start since the machine
              # booted
              def contract_leasing_never_ran(machine):
                machine.succeed(
                  "test \"$(systemctl show --value"
                  " --property ActiveEnterTimestampMonotonic ${service}.service)\""
                  " -eq 0"
                )

              with subtest("one client holds the lease"):
                retry(lambda _: len(contract_leasing_holders()) == 1, timeout_seconds=WAIT_STACK)
                holder = contract_leasing_holders()[0]
                waiter = other if holder is client else client

              with subtest("the other one does not, even after the lease could run out"):
                waiter.succeed("sleep ${builtins.toString (ttl * 2)}")
                contract_leasing_never_ran(waiter)
                holder.succeed("systemctl is-active ${service}.service")

              with subtest("after a release the other one holds it"):
                fault_stop(holder)
                waiter.wait_until_succeeds("systemctl is-active ${service}.service", timeout=WAIT_FAILOVER)

              with subtest("the one that comes back does not take it back"):
                fault_revive(holder)
                holder.wait_for_unit("multi-user.target", timeout=WAIT_UNIT)
                holder.succeed("sleep ${builtins.toString (ttl * 2)}")
                contract_leasing_never_ran(holder)
                waiter.succeed("systemctl is-active ${service}.service")
            '';
          }
        ]
      );
    };
}
