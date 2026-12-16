{ selfLib, ... }:

# NOTE: the client fetches the web client and its config.json, which every
# web client of Matrix reads its server from, and checks that it points at
# the chat; it opens no browser, so what the page does is left to the web
# client; the chat itself does not run, because the web client only needs
# its address, so the contract names one

{
  self.lib.test.testModules.contracts-webchat =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.contracts.webchat;

      clientMeta = machines.client.toh.meta;
      capabilities = machines.client.toh.capabilities;
      webchat = capabilities.webchat;
    in
    {
      options.toh.test.contracts.webchat = selfLib.test.contract.options "webchat" // {
        chatHost = lib.mkOption {
          type = lib.types.str;
          default = "chat.contract.toh";
          description = "The host of the chat that the web client is pointed at";
        };
      };

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          (selfLib.test.contract.base {
            inherit cfg;
            kind = config.toh.test.kind;
            names.${webchat.host} = clientMeta.relays;
            client = {
              toh.programs.pki.installCa = true;

              toh.programs.cli.enable = true;
            };
          })
          {
            defaults.toh.capabilities.chat.host = lib.mkDefault cfg.chatHost;

            toh.test.commands.suffix = ''
              import json as contract_json

              client.wait_until_succeeds("curl -sf ${webchat.url}/", timeout=WAIT_STACK)
              contract_config = contract_json.loads(client.succeed("curl -sf ${webchat.url}/config.json"))
              contract_server = contract_config["default_server_config"]["m.homeserver"]["base_url"]
              assert contract_server == "${capabilities.chat.url}", contract_server

              client.wait_until_succeeds("toh webchat | grep -F 'It opens'", timeout=WAIT_UP)
            '';
          }
        ]
      );
    };
}
