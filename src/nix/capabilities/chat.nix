{ selfLib, ... }:

{
  self.nixosModules.capabilities-chat = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      {
        options.toh.capabilities = {
          chat = {
            enable = lib.mkEnableOption "serving the chat capability from this machine";

            implementation = lib.mkOption {
              type = lib.types.nullOr (selfLib.implementing.type "chat");
              default = null;
              description = ''
                The implementation of the chat capability, the same on every machine of
                the cluster, or null for a cluster without it.
              '';
            };

            host = lib.mkOption {
              type = lib.types.str;
              description = "Chat server host (via proxy)";
            };

            port = lib.mkOption {
              type = lib.types.port;
              default = 443;
              description = "Chat server port (via proxy)";
            };

            serverName = lib.mkOption {
              type = lib.types.str;
              default = config.toh.capabilities.chat.host;
              defaultText = lib.literalExpression "config.toh.capabilities.chat.host";
              description = ''
                Name of the chat server, the part after the colon in the names
                of users and rooms. It is part of every name, so it cannot change
                once the server has users. A name other than the host needs its
                server well-known file served on that name.
              '';
            };

            url = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "https://${config.toh.capabilities.chat.host}:${builtins.toString config.toh.capabilities.chat.port}";
              defaultText = lib.literalExpression ''"https://''${config.toh.capabilities.chat.host}:''${builtins.toString config.toh.capabilities.chat.port}"'';
              description = "Chat server base URL (derived from host and port)";
            };

            apps = lib.mkOption {
              default = { };
              description = "App registration for ToH chat";
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, ... }:
                  {
                    options = {
                      user = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Application chat secrets owner linux user";
                      };

                      group = lib.mkOption {
                        type = lib.types.str;
                        default = name;
                        description = "Application chat secrets owner linux group";
                      };

                      invite = lib.mkOption {
                        type = lib.types.listOf lib.types.str;
                        default = [ ];
                        example = [ "@me:matrix.example.com" ];
                        description = "Chat users invited into the room of the app";
                      };
                    };
                  }
                )
              );
            };

            users = lib.mkOption {
              description = "Chat users of the apps on this machine, each with its own room";
              default = { };
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    name = lib.mkOption {
                      type = lib.types.str;
                      description = "Chat user name, without the server";
                    };

                    password = lib.mkOption {
                      type = lib.types.path;
                      description = "Path to the chat user password";
                    };

                    room = lib.mkOption {
                      type = lib.types.str;
                      description = "Alias of the room of the user, with the server";
                    };
                  };
                }
              );
            };
          };
        };
      };
  };
}
