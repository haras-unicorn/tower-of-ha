{ selfLib, ... }:

{
  self.nixosModules.services-valkey-users = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.valkey;

        proxyAttrs = selfLib.endpoints.endpoint.toAttrs config.toh.meta.proxies.valkey.endpoint;

        sans = [
          proxyAttrs.host
          config.toh.meta.network.ip
          "localhost"
          "127.0.0.1"
        ];

        valkeyUser = "valkey";
        valkeyGroup = "valkey";

        inherit (selfLib.users.ofService config { service = "valkey"; })
          usersList
          mergeByUser
          ;
        servesUsers = cfg.enable && usersList != [ ];
      in
      {
        options.toh.services.valkey.users = lib.mkOption {
          default = { };
          description = "Valkey ACL users";
          type = lib.types.attrsOf (
            lib.types.submodule [
              (selfLib.users.module {
                service = "valkey";
                osUsers = config.users.users;
                certs = selfLib.services.valkey.certs;
                files = {
                  password = {
                    file = selfLib.services.valkey.password;
                    description = "Path to user valkey password file";
                    type = lib.types.nullOr lib.types.path;
                  };
                  url = {
                    file = selfLib.services.valkey.url;
                    description = "Path to user valkey URL file";
                  };
                  ca = {
                    file = selfLib.services.valkey.certs.ca;
                    description = "Path to user valkey root certificate";
                  };
                  crt = {
                    file = selfLib.services.valkey.certs.crt;
                    description = "Path to user valkey certificate";
                  };
                  key = {
                    file = selfLib.services.valkey.certs.key;
                    description = "Path to user valkey key";
                  };
                };
              })
              (
                { name, config, ... }:
                {
                  options = {
                    active = lib.mkEnableOption "User ${name} active" // {
                      default = true;
                    };

                    prefix = lib.mkOption {
                      type = lib.types.oneOf [
                        lib.types.str
                        (lib.types.enum [
                          "all"
                          "none"
                        ])
                      ];
                      default = "${name}:";
                      description = "Key prefix for the ACL user";
                    };
                    channels = lib.mkOption {
                      type = lib.types.oneOf [
                        lib.types.str
                        (lib.types.enum [
                          "all"
                          "none"
                        ])
                      ];
                      default = config.prefix;
                      defaultText = lib.literalExpression "prefix";
                      description = "Channel prefix for the ACL user";
                    };
                    database = lib.mkOption {
                      type = lib.types.oneOf [
                        lib.types.ints.unsigned
                        (lib.types.enum [
                          "all"
                          "none"
                        ])
                      ];
                      description = "Database for ACL user";
                    };
                    permissions = lib.mkOption {
                      type = lib.types.listOf (lib.types.enum (builtins.attrValues selfLib.capabilities.kv.permissions));
                      description = "Permissions for ACL user";
                    };
                    denied = lib.mkOption {
                      type = lib.types.listOf (
                        lib.types.enum (
                          builtins.attrValues (
                            builtins.removeAttrs selfLib.capabilities.kv.permissions [
                              "all"
                              "none"
                              "health"
                            ]
                          )
                        )
                      );
                      default = [ selfLib.capabilities.kv.permissions.dangerous ];
                      description = ''
                        Command categories denied to the ACL user after its
                        permissions; the default keeps it from flushing every
                        key, changing the config or rewriting users
                      '';
                    };
                  };
                }
              )
            ]
          );
        };

        config = {
          toh.capabilities.kv.logins = lib.mkIf (selfLib.implementing.provides config "kv" "valkey") (
            builtins.listToAttrs (
              builtins.map (
                { user, password, ... }:
                {
                  name = user;
                  value = {
                    password = if password == null then null else "valkey-${user}-pass";
                    certificate = "valkey-${user}-public";
                    key = "valkey-${user}-private";
                    authority = "openssl-ca-public";
                  };
                }
              ) (builtins.filter ({ generateSecrets, ... }: generateSecrets) usersList)
            )
          );

          toh.meta.sops.secrets = lib.mkMerge [
            (lib.mkIf servesUsers {
              "valkey-acl" = {
                owner = valkeyUser;
                group = valkeyGroup;
                mode = "0400";
              };
            })
            (mergeByUser (
              {
                user,
                installSecrets,
                url,
                ca,
                crt,
                key,
                password,
                owner,
                group,
                ...
              }:
              lib.mkIf installSecrets (
                selfLib.programs.pki.sopsSecrets {
                  name = "valkey-${user}";
                  ca = "valkey-${user}-ca";
                  attrs = { inherit owner group; };
                  paths = {
                    inherit ca;
                    public = crt;
                    private = key;
                  };
                }
                // {
                  "valkey-${user}-url" = {
                    inherit owner group;
                    path = url;
                    mode = "0400";
                  };
                  "valkey-${user}-pass" = {
                    inherit owner group;
                    path = lib.mkIf (password != null) password;
                    mode = "0400";
                  };
                }
              )
            ))
          ];

          toh.meta.cryl.machine = lib.mkMerge [
            (lib.mkIf servesUsers (
              lib.mkAfter [
                {
                  "valkey-acl" = {
                    generations = [
                      {
                        generator = "mustache";
                        arguments = {
                          name = "valkey-acl";
                          renew = true;
                          listing = {
                            type = "map";
                            value = builtins.listToAttrs (
                              builtins.concatMap (
                                { user, generateSecrets, ... }:
                                lib.optional generateSecrets {
                                  name = "VALKEY_${lib.toUpper user}_PASS";
                                  value = "cluster/valkey-${user}-pass";
                                }
                              ) usersList
                            );
                          };
                          template = builtins.concatStringsSep "\n" (
                            builtins.map (
                              {
                                user,
                                active,
                                password,
                                prefix,
                                channels,
                                database,
                                permissions,
                                denied,
                                generateSecrets,
                                ...
                              }:
                              let
                                activePart = if active then "on" else "off";
                                passwordPart = if password == null then "nopass" else ">{{{VALKEY_${lib.toUpper user}_PASS}}}";
                                keysPart =
                                  if prefix == "all" then
                                    "allkeys"
                                  else if prefix == "none" then
                                    "resetkeys"
                                  else
                                    "~${prefix}*";
                                channelsPart =
                                  if channels == "all" then
                                    "allchannels"
                                  else if channels == "none" then
                                    "resetchannels"
                                  else
                                    "&${channels}*";
                                permissionPart = builtins.concatStringsSep " " (
                                  builtins.map (
                                    permission:
                                    if permission == "all" then
                                      "allcommands"
                                    else if permission == "health" then
                                      "+ping +info"
                                    else if permission == "none" then
                                      "nocommands"
                                    else
                                      "+@${permission}"
                                  ) permissions
                                );
                                deniedPart = builtins.concatStringsSep " " (builtins.map (category: "-@${category}") denied);
                                databasePart =
                                  if database == "all" then
                                    "alldbs"
                                  else if database == "none" then
                                    "resetdbs"
                                  else
                                    "db=${builtins.toString database}";
                              in
                              lib.optionalString generateSecrets (
                                builtins.concatStringsSep " " (
                                  builtins.filter (part: part != "") [
                                    "user"
                                    user
                                    activePart
                                    passwordPart
                                    keysPart
                                    channelsPart
                                    databasePart
                                    permissionPart
                                    deniedPart
                                  ]
                                )
                              )
                            ) usersList
                          );
                        };
                      }
                    ];
                  };
                }
              ]
            ))
            (mergeByUser (
              {
                user,
                installSecrets,
                ca,
                crt,
                key,
                ...
              }:
              lib.mkIf installSecrets [
                {
                  "valkey-${user}" = {
                    generations = [
                      {
                        generator = "copy";
                        arguments = {
                          renew = true;
                          from = "cluster/valkey-${user}-pass";
                          to = "valkey-${user}-pass";
                        };
                      }
                      (selfLib.programs.pki.tlsLeaf {
                        name = "valkey-${user}";
                        commonName = user;
                        inherit sans;
                      })
                      {
                        generator = "mustache";
                        arguments = {
                          name = "valkey-${user}-url";
                          renew = true;
                          listing = {
                            type = "map";
                            value = {
                              VALKEY_USER_PASS = "cluster/valkey-${user}-pass";
                            };
                          };
                          template = selfLib.url.makeUrl {
                            protocol = "rediss";
                            inherit (proxyAttrs) host port;
                            inherit user;
                            password = "{{{VALKEY_USER_PASS}}}";
                            parameters = {
                              ssl = "True";
                              ssl_cert_reqs = "required";
                              ssl_ca_path = ca;
                              ssl_certfile = crt;
                              ssl_keyfile = key;
                            };
                          };
                        };
                      }
                    ];
                  };
                }
              ]
            ))
          ];

          toh.meta.cryl.cluster = mergeByUser (
            { user, generateSecrets, ... }:
            lib.mkIf generateSecrets [
              {
                "valkey-${user}" = {
                  generations = [
                    {
                      generator = "key";
                      arguments = {
                        name = "valkey-${user}-pass";
                      };
                    }
                  ];
                };
              }
            ]
          );

          toh.services.valkey.createUserGroup = mergeByUser (
            { installSecrets, ... }: lib.mkIf installSecrets true
          );

          toh.programs.pki.generateCa = mergeByUser ({ generateSecrets, ... }: lib.mkIf generateSecrets true);
        };
      };
  };
}
