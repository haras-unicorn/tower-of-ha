{ selfLib, ... }:

let
  repository = "/root/backups";

  files = "/srv/files";

  # NOTE: the tests run the CLI as root, whose shell has no XDG_RUNTIME_DIR,
  # where the CLI keeps its private files and its mounts
  toh = command: "mkdir -p -m 700 /root/runtime && XDG_RUNTIME_DIR=/root/runtime toh ${command}";

  sql = statement: toh "database --user postgres --database kept -t -A -c \"${statement}\"";

  s3 = command: toh "s3 --user admin ${command}";

  # NOTE: `toh json backup list` shows one line per backup
  capabilities =
    arguments: expected:
    "${toh "json backup list ${arguments}"} | jq -rs '.[0].record.capabilities[]' | paste -sd , | grep -x ${expected}";

  # NOTE: a string of JSON is a string of Python too, so the commands need no
  # quoting of their own
  succeed = command: "node1.succeed(${builtins.toJSON command})";

  waitFor =
    target: ''node1.wait_until_succeeds("systemctl is-active ${target}", timeout=WAIT_STACK)'';

  waitForDatabase = ''
    ${waitFor "toh-database-online.target"}
    node1.wait_until_succeeds(${builtins.toJSON (toh "database --user postgres -c 'select 1'")}, timeout=WAIT_STACK)
  '';

  makeDatabase = ''
    ${succeed (toh "database --user postgres -c 'create database kept'")}
    ${succeed (sql "create table rows (value text)")}
    ${succeed (sql "insert into rows values ('kept')")}
  '';

  checkDatabase = succeed "${sql "select value from rows"} | grep -x kept";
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
      ${waitForDatabase}
      ${makeDatabase}

      ${succeed (toh "backup init --repository ${repository}")}
      ${succeed (toh "backup database --repository ${repository}")}
      ${succeed (capabilities "--repository ${repository}" "database")}

      ${succeed (sql "delete from rows")}
      ${succeed (toh "yes restore database --repository ${repository} --database kept")}
      ${checkDatabase}

      ${succeed (toh "database --user postgres -c 'drop database kept'")}
      ${succeed (toh "yes restore database --repository ${repository}")}
      ${checkDatabase}
    '';
  };

  # NOTE: a row, an object and a file, which change after the backup, next to
  # an object and a file that come after it, which the restore has to remove
  self.nixosTests.services-cli-backup = selfLib.test.makeNixosTest {
    toh.test.tier = 1;
    toh.test.clusters.node = {
      amount = 3;
      module = {
        toh.programs.cli.enable = true;
        toh.programs.backup.repository = repository;
        toh.capabilities.leasing.enable = true;
        toh.capabilities.dns.enable = true;
        toh.capabilities.proxy.enable = true;
        toh.capabilities.database.enable = true;
        toh.capabilities.s3.enable = true;
        toh.capabilities.filesystem.enable = true;
        toh.capabilities.filesystem.mounts.${files} = { };
      };
    };

    toh.test.commands.suffix = ''
      ${waitForDatabase}
      ${waitFor "toh-s3-online.target"}
      ${waitFor "toh-filesystem-online.target"}
      ${makeDatabase}
      ${succeed "echo kept > /root/kept && ${s3 "put /root/kept s3://admin/kept"}"}
      ${succeed "echo kept > ${files}/kept"}

      ${succeed (toh "backup init")}
      ${succeed (toh "backup")}
      ${succeed (capabilities "" "database,filesystem,s3")}

      ${succeed (sql "delete from rows")}
      ${succeed "echo changed > /root/changed && ${s3 "put /root/changed s3://admin/kept"}"}
      ${succeed (s3 "put /root/changed s3://admin/extra")}
      ${succeed "echo changed > ${files}/kept && echo extra > ${files}/extra"}

      ${succeed (toh "yes restore")}
      ${checkDatabase}
      ${succeed "${s3 "get --force s3://admin/kept /root/restored"} && grep -x kept /root/restored"}
      ${succeed "test -z \"$(${s3 "ls s3://admin/extra"})\""}
      ${succeed "grep -x kept ${files}/kept && test ! -e ${files}/extra"}
    '';
  };
}
