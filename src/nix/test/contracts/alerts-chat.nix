{ selfLib, ... }:

# NOTE: the client fires an alert of its own and is a chat user that the
# capability invites into the room of the alerts; it joins every room it is
# invited to and reads the alert there, so it needs nothing of the bridge

{
  self.lib.test.testModules.contracts-alerts-chat =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.contracts.alerts-chat;

      app = selfLib.test.contract.app;
      alert = "ContractAlertsChat";

      clientMeta = machines.client.toh.meta;
      chat = machines.client.toh.capabilities.chat;
      invitee = "@${chat.users.${app}.name}:${chat.serverName}";
    in
    {
      options.toh.test.contracts.alerts-chat = selfLib.test.contract.options "alerts-chat";

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          (selfLib.test.contract.base {
            inherit cfg;
            kind = config.toh.test.kind;
            names.${chat.host} = clientMeta.relays;
            client =
              { config, pkgs, ... }:
              let
                chat = config.toh.capabilities.chat;
                user = chat.users.${app};
                authorization = "/root/contract-authorization";
              in
              {
                toh.capabilities.chat.apps.${app} = { };

                toh.capabilities.metrics.alerts.${alert} = {
                  expression = "vector(1)";
                  for = "0s";
                  summary = "The contract always fires this";
                };

                toh.programs.pki.installCa = true;

                toh.programs.cli.enable = true;

                environment.systemPackages = [
                  (pkgs.writeShellApplication {
                    name = "contract-alerts-chat";
                    runtimeInputs = [
                      pkgs.curl
                      pkgs.jq
                    ];
                    # NOTE: jq programs use $ for their own variables in single quotes
                    excludeShellChecks = [ "SC2016" ];
                    text = ''
                      api=${chat.url}/_matrix/client/v3

                      fetch() {
                        curl --silent --fail --header @${authorization} "$@"
                      }

                      encode() {
                        jq --null-input --raw-output --arg value "$1" '$value | @uri'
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
                            > ${authorization}
                          ;;
                        read)
                          sync="$(fetch "$api/sync?timeout=0")"
                          for room in $(jq --raw-output '.rooms.invite // {} | keys[]' <<<"$sync"); do
                            fetch --request POST --json '{}' "$api/rooms/$(encode "$room")/join" > /dev/null
                          done
                          for room in $(jq --raw-output '.rooms.join // {} | keys[]' <<<"$sync"); do
                            fetch "$api/rooms/$(encode "$room")/messages?dir=b&limit=20" \
                              | jq --raw-output '.chunk[] | select(.type == "m.room.message") | .content.body'
                          done
                          ;;
                      esac
                    '';
                  })
                ];
              };
          })
          {
            defaults.toh.capabilities.alerts-chat.invite = [ invitee ];

            toh.test.commands.suffix = ''
              client.wait_until_succeeds("contract-alerts-chat login", timeout=WAIT_STACK)
              client.wait_until_succeeds(
                "contract-alerts-chat read | grep -F ${alert} > /dev/null", timeout=WAIT_ALERT
              )
              client.succeed("toh alerts-chat test")
              client.wait_until_succeeds(
                "contract-alerts-chat read | grep -F TohCliTest > /dev/null", timeout=WAIT_UP
              )
            '';
          }
        ]
      );
    };
}
