{ selfLib, ... }:

let
  repository = "/root/backups";

  # NOTE: the tests run the CLI as root, whose shell has no XDG_RUNTIME_DIR,
  # where the CLI keeps the files of a backup on the way
  toh = command: "mkdir -p -m 700 /root/runtime && XDG_RUNTIME_DIR=/root/runtime toh ${command}";

  sql = statement: toh "database --user postgres --database kept -t -A -c \"${statement}\"";

  # NOTE: a string of JSON is a string of Python too, so the commands need no
  # quoting of their own
  succeed = command: "node1.succeed(${builtins.toJSON command})";
in
{
  # NOTE: a database of its own, which the backup has to bring back after its
  # row is gone and after the database itself is gone
  self.nixosTests.services-cli-backup-database = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.programs.cli.enable = true;
        toh.capabilities.leasing.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.database.enable = true;
      };
    };

    toh.test.commands.suffix = ''
      node1.wait_until_succeeds("systemctl is-active toh-database-online.target", timeout=WAIT_STACK)
      node1.wait_until_succeeds(${builtins.toJSON (toh "database --user postgres -c 'select 1'")}, timeout=WAIT_STACK)
      ${succeed (toh "database --user postgres -c 'create database kept'")}
      ${succeed (sql "create table rows (value text)")}
      ${succeed (sql "insert into rows values ('kept')")}

      ${succeed (toh "backup init --repository ${repository}")}
      ${succeed (toh "backup database --repository ${repository}")}
      ${succeed (
        toh "json backup list --repository ${repository} | jq -e '.[0].capability == \"database\"'"
      )}

      ${succeed (sql "delete from rows")}
      ${succeed (toh "yes restore database --repository ${repository} --database kept")}
      ${succeed "${sql "select value from rows"} | grep -x kept"}

      ${succeed (toh "database --user postgres -c 'drop database kept'")}
      ${succeed (toh "yes restore database --repository ${repository}")}
      ${succeed "${sql "select value from rows"} | grep -x kept"}
    '';
  };
}
