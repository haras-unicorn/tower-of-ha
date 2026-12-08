{ selfLib, ... }:

let
  machine = {
    toh.services.chrony-client.enable = true;

    systemd.services.time-dependant = selfLib.systemd.follows [ "toh-time-synchronized.target" ] // {
      description = "Service dependant on time synchronization";
      script = ''
        while true; do
          sleep 10
          timedatectl
        done
      '';
    };
  };
in
{
  self.nixosTests.services-chrony-client = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.ntp.enable = true;

    containers.machine = machine;

    toh.test.commands.suffix =
      { nodes, ... }:
      ''
        machine.succeed("which chronyd")
        machine.succeed("which chronyc")
        machine.wait_for_unit("toh-time-synchronized.target", timeout=WAIT_UNIT)
        machine.wait_until_succeeds("chronyc -n sources | grep -q '${nodes.ntp.toh.meta.network.ip}'", timeout=WAIT_SETTLE)

        # NOTE: a stop through systemd, which does not restart chronyd, so the
        # test starts it again; the target and what follows it go down with it
        machine.succeed("systemctl stop chronyd")
        machine.fail("systemctl is-active toh-time-synchronized.target")
        machine.fail("systemctl is-active time-dependant.service")
        machine.succeed("systemctl start chronyd")
        machine.wait_until_succeeds("systemctl is-active chronyd-sync-wait.service", timeout=WAIT_SETTLE)
        machine.wait_until_succeeds("systemctl is-active toh-time-synchronized.target", timeout=WAIT_SETTLE)
        machine.wait_until_succeeds("systemctl is-active time-dependant.service", timeout=WAIT_SETTLE)

        # NOTE: chronyd exits on its own, and systemd restarts it
        # (`Restart=always`), with the target and what follows it
        machine.succeed("pkill -sigterm chronyd")
        machine.wait_until_fails("systemctl is-active toh-time-synchronized.target", timeout=WAIT_SETTLE)
        machine.wait_until_fails("systemctl is-active time-dependant.service", timeout=WAIT_SETTLE)
        machine.wait_until_succeeds("systemctl is-active chronyd-sync-wait.service", timeout=WAIT_SETTLE)
        machine.wait_until_succeeds("systemctl is-active toh-time-synchronized.target", timeout=WAIT_SETTLE)
        machine.wait_until_succeeds("systemctl is-active time-dependant.service", timeout=WAIT_SETTLE)

        # NOTE: chronyd crashes; systemd restarts it too, and the start only
        # makes sure it runs
        machine.succeed("pkill -sigkill chronyd")
        machine.wait_until_fails("systemctl is-active toh-time-synchronized.target", timeout=WAIT_SETTLE)
        machine.wait_until_fails("systemctl is-active time-dependant.service", timeout=WAIT_SETTLE)
        machine.succeed("systemctl start chronyd")
        machine.wait_until_succeeds("systemctl is-active chronyd-sync-wait.service", timeout=WAIT_SETTLE)
        machine.wait_until_succeeds("systemctl is-active toh-time-synchronized.target", timeout=WAIT_SETTLE)
        machine.wait_until_succeeds("systemctl is-active time-dependant.service", timeout=WAIT_SETTLE)
      '';
  };

  # NOTE: containers share the clock of the host, so the container test runs
  # chrony with -x; this test sets the clock of a vm
  self.nixosTests.services-chrony-client-clock = selfLib.test.makeNixosTest {
    toh.test.tier = 3;
    toh.test.kind = "vm";
    toh.test.ntp.enable = true;

    nodes.machine = machine;

    toh.test.commands.suffix = ''
      skew_seconds = 3600
      tolerance_seconds = 5

      def clock_offset():
        return int(machine.succeed("date +%s")) - int(ntp.succeed("date +%s"))

      machine.wait_until_succeeds("systemctl is-active toh-time-synchronized.target", timeout=WAIT_SETTLE)

      machine.succeed("systemctl stop chronyd")
      machine.succeed(f"date -s @$(( $(date +%s) + {skew_seconds} ))")
      offset = clock_offset()
      assert offset > skew_seconds - tolerance_seconds, f"the clock did not move: {offset}s off"

      machine.succeed("systemctl start chronyd")
      machine.wait_until_succeeds("systemctl is-active toh-time-synchronized.target", timeout=WAIT_SETTLE)
      machine.wait_until_succeeds("systemctl is-active time-dependant.service", timeout=WAIT_SETTLE)
      offset = clock_offset()
      assert abs(offset) < tolerance_seconds, f"chrony did not set the clock: {offset}s off"
    '';
  };
}
