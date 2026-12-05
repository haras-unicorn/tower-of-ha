{ lib, selfLib, ... }:

{
  /**
    The helpers over the registers of the cluster, like the ports of a machine
    in `toh.meta.ports` and the KV databases in `toh.capabilities.kv`: an
    `attrsOf str` from a number to the name of what takes it, where two names
    on one number make the evaluation fail.
  */
  self.lib.registers = {
    /**
      The definition of a register the other way round: from the name to the
      number. It is a definition of the module system and not a plain
      attribute set, so that a name on two numbers fails to evaluate.
    */
    inverse =
      register: lib.mkMerge (lib.mapAttrsToList (number: name: { ${name} = lib.toInt number; }) register);

    /**
      The numbers that two names take among the registers of several
      machines, with the names, which no machine sees from its own register.
      The same name on the same number on two machines is no clash.
    */
    clashes =
      registers:
      lib.filterAttrs (_: names: builtins.length (lib.unique names) > 1) (lib.zipAttrs registers);
  };

  self.unitTests.registers =
    let
      inverse =
        register:
        (lib.evalModules {
          modules = [
            {
              options.at = lib.mkOption {
                type = lib.types.attrsOf lib.types.ints.unsigned;
              };
              config.at = selfLib.registers.inverse register;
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

      test-inverse-name-on-two-numbers-fails = {
        expr =
          (builtins.tryEval (
            builtins.deepSeq (inverse {
              "5432" = "patroni";
              "8008" = "patroni";
            }) true
          )).success;
        expected = false;
      };

      test-clashes-none = {
        expr = selfLib.registers.clashes [
          { "1" = "a"; }
          {
            "1" = "a";
            "2" = "b";
          }
        ];
        expected = { };
      };

      test-clashes-two-names-on-two-machines = {
        expr = selfLib.registers.clashes [
          { "1" = "a"; }
          { "1" = "b"; }
        ];
        expected = {
          "1" = [
            "a"
            "b"
          ];
        };
      };
    };
}
