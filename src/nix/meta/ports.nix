{ lib, selfLib, ... }:

let
  protocols = [
    "tcp"
    "udp"
  ];
in
{
  self.nixosModules.meta-ports = {
    flake = true;
    value =
      { lib, config, ... }:
      {
        options.toh.meta.ports = lib.genAttrs protocols (protocol: {
          register = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
            example = {
              "5432" = "patroni-postgres";
            };
            description = ''
              The ${protocol} ports that services on this machine listen on,
              from the port number to the name of what listens. A service
              registers every port it sets or opens, and two names on one
              port make the machine fail to evaluate, which finds the clash
              before anything runs. The same name on a port twice is fine.
            '';
          };

          at = lib.mkOption {
            type = lib.types.attrsOf lib.types.port;
            default = { };
            example = {
              patroni-postgres = 5432;
            };
            description = ''
              The ${protocol} ports of this machine the other way round, from
              the name to the port number, made from `register`. A name on two
              ports makes the machine fail to evaluate.
            '';
          };
        });

        config = {
          toh.meta.ports = lib.genAttrs protocols (protocol: {
            at = selfLib.ports.inverse config.toh.meta.ports.${protocol}.register;
          });

          # NOTE: the module system finds a clash only when it merges the
          # value, and nothing reads the ports of most machines, so this
          # assertion reads them; NixOS checks the assertions of every
          # machine it builds, and the assertion itself never fails
          assertions = builtins.map (protocol: {
            assertion = builtins.all builtins.isInt (builtins.attrValues config.toh.meta.ports.${protocol}.at);
            message = "The ${protocol} ports of this machine clash.";
          }) protocols;
        };
      };
  };

  /**
    The helpers over the ports that services register in `toh.meta.ports`.
  */
  self.lib.ports = {
    inherit protocols;

    /**
      The definition of a registry the other way round: from the name to the
      port number. It is a definition of the module system and not a plain
      attribute set, so that a name on two ports fails to evaluate.
    */
    inverse =
      register: lib.mkMerge (lib.mapAttrsToList (port: name: { ${name} = lib.toInt port; }) register);
  };

  self.unitTests.ports =
    let
      inverse =
        register:
        (lib.evalModules {
          modules = [
            {
              options.at = lib.mkOption {
                type = lib.types.attrsOf lib.types.port;
              };
              config.at = selfLib.ports.inverse register;
            }
          ];
        }).config.at;
    in
    {
      test-inverse = {
        expr = inverse {
          "5432" = "patroni-postgres";
          "8008" = "patroni-api";
        };
        expected = {
          patroni-postgres = 5432;
          patroni-api = 8008;
        };
      };

      test-inverse-empty = {
        expr = inverse { };
        expected = { };
      };

      test-inverse-name-on-two-ports-fails = {
        expr =
          (builtins.tryEval (
            builtins.deepSeq (inverse {
              "5432" = "patroni";
              "8008" = "patroni";
            }) true
          )).success;
        expected = false;
      };
    };
}
