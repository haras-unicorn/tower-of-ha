{ lib, ... }:

let
  /**
    The users of a service, from its users option, as usersList, and
    mergeByUser, which merges a definition for each user into an option. Every
    user in the list has its name in both name and user, and the machine user
    that owns its secrets in owner. extend adds attributes to each user, from
    its name and its value in the option, and wins over the ones above.
  */
  ofService =
    config:
    {
      service,
      extend ? _: { },
    }:
    let
      usersList = builtins.map (
        { name, value }:
        value
        // {
          inherit name;
          user = name;
          owner = value.user;
        }
        // extend { inherit name value; }
      ) (lib.attrsToList config.toh.services.${service}.users);
    in
    {
      inherit usersList;

      mergeByUser = forEachUser: lib.mkMerge (builtins.map forEachUser usersList);
    };

  /**
    Where the secrets of a service user go: under the home of the machine user
    of the same name, by the user path of the service with its `~`, or in a
    folder of its own under the root path of the service, for a user that is
    not a machine user, has no home, or is in rootUsers.
  */
  secretsDirectory =
    {
      osUsers,
      certs,
      rootUsers,
      name,
    }:
    if
      builtins.elem name rootUsers
      || !builtins.elem name (builtins.attrNames osUsers)
      || osUsers.${name}.home == "/var/empty"
    then
      "${certs.root}/${name}"
    else
      builtins.replaceStrings [ "~" ] [ osUsers.${name}.home ] certs.user;

  /**
    The submodule of the options every user of a service has: the owner of its
    secrets, whether this machine installs them and whether the cluster
    generates them, which installing implies. files are the paths of its
    secrets, each a file name in the secrets directory of the user, a
    description and, if not a path, a type.
  */
  module =
    {
      service,
      osUsers,
      certs,
      rootUsers ? [ ],
      files,
    }:
    { name, config, ... }:
    let
      directory = secretsDirectory {
        inherit
          osUsers
          certs
          rootUsers
          name
          ;
      };
    in
    {
      options = {
        installSecrets = lib.mkEnableOption "${service} user secrets installation";

        generateSecrets = lib.mkEnableOption "${service} user secrets generation";

        user = lib.mkOption {
          type = lib.types.str;
          default = name;
          description = "User owner of secrets";
        };
        group = lib.mkOption {
          type = lib.types.str;
          default = name;
          description = "Group owner of secrets";
        };
      }
      // builtins.mapAttrs (
        _:
        {
          file,
          description,
          type ? lib.types.path,
        }:
        lib.mkOption {
          inherit type description;
          default = "${directory}/${file}";
          defaultText = lib.literalExpression ''"${directory}/${file}"'';
        }
      ) files;

      config = {
        generateSecrets = lib.mkIf config.installSecrets true;
      };
    };

  exampleCerts = {
    root = "/etc/example/certs";
    user = "~/.example/certs";
  };

  exampleOsUsers = {
    alice.home = "/home/alice";
    example.home = "/var/empty";
  };

  exampleUsers =
    (lib.evalModules {
      modules = [
        {
          options.users = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (module {
                service = "example";
                osUsers = exampleOsUsers;
                certs = exampleCerts;
                files.url = {
                  file = "user.url";
                  description = "Path to the URL";
                };
              })
            );
          };
          config.users = {
            alice.installSecrets = true;
            bob.group = "users";
          };
        }
      ];
    }).config.users;
in
{
  self.lib.users = {
    inherit ofService secretsDirectory module;
  };

  self.unitTests.users = {
    test-of-service-users-list = {
      expr =
        (ofService
          {
            toh.services.example.users.alice.user = "owner";
          }
          {
            service = "example";
            extend = { value, ... }: { owner = "${value.user}-extended"; };
          }
        ).usersList;
      expected = [
        {
          name = "alice";
          user = "alice";
          owner = "owner-extended";
        }
      ];
    };

    test-merge-by-user = {
      expr =
        (ofService {
          toh.services.example.users = {
            alice.user = "alice";
            bob.user = "bob";
          };
        } { service = "example"; }).mergeByUser
          ({ name, ... }: name);
      expected = lib.mkMerge [
        "alice"
        "bob"
      ];
    };

    test-secrets-directory-home = {
      expr = secretsDirectory {
        osUsers = exampleOsUsers;
        certs = exampleCerts;
        rootUsers = [ ];
        name = "alice";
      };
      expected = "/home/alice/.example/certs";
    };

    test-secrets-directory-no-home = {
      expr = secretsDirectory {
        osUsers = exampleOsUsers;
        certs = exampleCerts;
        rootUsers = [ ];
        name = "example";
      };
      expected = "/etc/example/certs/example";
    };

    test-secrets-directory-not-machine-user = {
      expr = secretsDirectory {
        osUsers = exampleOsUsers;
        certs = exampleCerts;
        rootUsers = [ ];
        name = "bob";
      };
      expected = "/etc/example/certs/bob";
    };

    test-secrets-directory-root-user = {
      expr = secretsDirectory {
        osUsers = exampleOsUsers;
        certs = exampleCerts;
        rootUsers = [ "alice" ];
        name = "alice";
      };
      expected = "/etc/example/certs/alice";
    };

    test-module-install-generates = {
      expr = {
        inherit (exampleUsers.alice) installSecrets generateSecrets;
      };
      expected = {
        installSecrets = true;
        generateSecrets = true;
      };
    };

    test-module-defaults = {
      expr = {
        inherit (exampleUsers.bob)
          installSecrets
          generateSecrets
          user
          group
          url
          ;
      };
      expected = {
        installSecrets = false;
        generateSecrets = false;
        user = "bob";
        group = "users";
        url = "/etc/example/certs/bob/user.url";
      };
    };

    test-module-file-in-home = {
      expr = exampleUsers.alice.url;
      expected = "/home/alice/.example/certs/user.url";
    };
  };
}
