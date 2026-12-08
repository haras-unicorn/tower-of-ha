{ selfLib, ... }:

{
  # NOTE: the test reads the room as the user of the bridge, which is in the
  # room already
  self.nixosTests.services-matrix-alertmanager-receiver = selfLib.test.makeNixosTest (
    { machineList, ... }:
    let
      first = builtins.head machineList;
      alert = "TohTest";
    in
    {
      toh.test.tier = 1;
      toh.test.clusters.node = {
        amount = 3;
        module =
          { config, pkgs, ... }:
          let
            chat = config.toh.capabilities.chat;
            user = chat.users.alerts;
            invitee = "@${chat.users.reader.name}:${chat.serverName}";
          in
          {
            imports = [ selfLib.services.alertmanager.testServer ];

            # NOTE: someone to invite into the room of the alerts, a chat
            # user that another app has
            toh.capabilities.chat.apps.reader = { };
            users.groups.reader = { };
            users.users.reader = {
              isSystemUser = true;
              group = "reader";
            };
            toh.capabilities.alerts-chat.invite = [ invitee ];

            # NOTE: synapse-apps, the bridge and the test all log in from the
            # first machine, more often than the default burst of logins per
            # address allows (see docs/todo.md)
            services.matrix-synapse.settings.rc_login.address = {
              per_second = 1000;
              burst_count = 1000;
            };

            toh.capabilities.database.enable = true;
            toh.capabilities.filesystem.enable = true;
            toh.capabilities.kv.enable = true;
            toh.capabilities.chat.enable = true;
            toh.capabilities.alerts-chat.enable = true;

            toh.capabilities.metrics.alerts.${alert} = {
              expression = "vector(1)";
              for = "0s";
              summary = "The test always fires this";
            };

            environment.systemPackages = [
              (pkgs.writeShellApplication {
                name = "alerts-chat";
                runtimeInputs = [
                  pkgs.curl
                  pkgs.jq
                ];
                # NOTE: jq programs use $ for their own variables in single quotes
                excludeShellChecks = [ "SC2016" ];
                text = ''
                  api=${chat.url}/_matrix/client/v3

                  room() {
                    alias="$(jq --null-input --raw-output --arg value '${user.room}' '$value | @uri')"
                    curl --silent --fail --header @/root/authorization \
                      "$api/directory/room/$alias" | jq --raw-output '.room_id | @uri'
                  }

                  case "$1" in
                    login)
                      jq --null-input --rawfile password ${user.password} '{
                        type: "m.login.password",
                        identifier: { type: "m.id.user", user: "${user.name}" },
                        password: ($password | rtrimstr("\n"))
                      }' \
                        | curl --silent --fail "$api/login" --json @- \
                        | jq --raw-output '"Authorization: Bearer " + .access_token' \
                        > /root/authorization
                      ;;
                    read)
                      curl --silent --fail --header @/root/authorization \
                        "$api/rooms/$(room)/messages?dir=b&limit=20" \
                        | jq --raw-output \
                          '.chunk[] | select(.type == "m.room.message") | .content | .body, .formatted_body'
                      ;;
                    invited)
                      curl --silent --fail --header @/root/authorization \
                        "$api/rooms/$(room)/members?membership=invite" \
                        | jq --raw-output '.chunk[].state_key'
                      ;;
                  esac
                '';
              })
            ];
          };
      };

      # NOTE: every bridge logs in as the same user until it runs, so the
      # test logs in only after all of them run
      toh.test.commands.perNodeInCluster.node = [
        ''command_node.wait_until_succeeds("systemctl is-active alertmanager-matrix.service", timeout=WAIT_STACK)''
      ];

      toh.test.commands.suffix = ''
        ${first.toh.meta.machine.name}.wait_until_succeeds("alerts-chat login", timeout=WAIT_SETTLE)
        ${first.toh.meta.machine.name}.wait_until_succeeds(
          "alerts-chat read | grep -F ${alert} > /dev/null", timeout=WAIT_STACK
        )
        ${first.toh.meta.machine.name}.wait_until_succeeds(
          "alerts-chat invited | grep -Fx '@${first.toh.capabilities.chat.users.reader.name}:${first.toh.capabilities.chat.serverName}'",
          timeout=WAIT_SETTLE,
        )
      '';
    }
  );
}
