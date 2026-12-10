{ lib, selfLib, ... }:

let
  exampleConfig = implementation: enable: {
    toh.capabilities.database = {
      inherit enable implementation;
    };
    toh.meta.cluster.machineList = [
      { config.toh.services.patroni.enable = enable; }
    ];
  };

  evalType =
    capability: value:
    (lib.evalModules {
      modules = [
        {
          options.implementation = lib.mkOption {
            type = selfLib.implementing.type capability;
          };
          config.implementation = value;
        }
      ];
    }).config.implementation;
in
{
  /**
    How a capability finds its implementations and how an implementation
    follows its capability. Every implementation registers itself in
    self.lib.implementations, with the capabilities it implements and the
    module of its options, and these helpers go over that registry and
    nothing else.
  */
  self.lib.implementing = {
    /**
      The names of the implementations of a capability.
    */
    of =
      capability:
      builtins.attrNames (
        lib.filterAttrs (
          _: implementation: builtins.elem capability implementation.capabilities
        ) selfLib.implementations
      );

    /**
      The type of the implementation of a capability: the tag of one
      implementation with its options, or only its name, which is its tag
      with every option at its default.
    */
    type =
      capability:
      let
        names = selfLib.implementing.of capability;

        tags = lib.types.attrTag (
          lib.genAttrs names (
            name:
            lib.mkOption {
              type = lib.types.submodule selfLib.implementations.${name}.options;
              description = "The ${name} implementation of the ${capability} capability";
            }
          )
        );
      in
      lib.types.coercedTo (lib.types.enum names) (name: { ${name} = { }; }) tags;

    /**
      Whether the capability picks the implementation, on any machine.
    */
    picked =
      config: capability: implementation:
      let
        picked = config.toh.capabilities.${capability}.implementation;
      in
      picked != null && picked ? ${implementation};

    /**
      Whether the implementation provides the capability to the cluster: the
      capability picks it and a machine of the cluster runs it.
    */
    provides =
      config: capability: implementation:
      selfLib.implementing.picked config capability implementation
      && selfLib.cluster.anyServiceMachines config implementation;

    /**
      Whether any implementation provides the capability to the cluster, like
      for the commands of the capability in the CLI.
    */
    provided =
      config: capability:
      let
        picked = config.toh.capabilities.${capability}.implementation;
      in
      picked != null
      && builtins.any (implementation: selfLib.implementing.provides config capability implementation) (
        builtins.attrNames picked
      );

    /**
      The module with which the service of an implementation follows its
      capability: when the capability is on on this machine and picks the
      implementation, the service is on, with the options of its tag, as
      defaults, so that what is set on the service itself wins.
    */
    follow =
      capability: implementation:
      { config, ... }:
      let
        cfg = config.toh.capabilities.${capability};

        picked = selfLib.implementing.picked config capability implementation;

        # NOTE: the module system reads the names of what an mkIf defines
        # before its condition, so the tag is read only once it is picked
        tag = if picked then cfg.implementation.${implementation} else { };
      in
      {
        config = lib.mkIf (cfg.enable && picked) {
          toh.services.${implementation} = {
            enable = lib.mkDefault true;
          }
          // builtins.mapAttrs (_: lib.mkDefault) tag;
        };
      };
  };

  self.unitTests.implementing = {
    test-of = {
      expr = selfLib.implementing.of "database";
      expected = [ "patroni" ];
    };

    test-type-name = {
      expr = evalType "database" "patroni";
      expected = {
        patroni = { };
      };
    };

    test-type-tag = {
      expr = evalType "database" { patroni = { }; };
      expected = {
        patroni = { };
      };
    };

    test-picked = {
      expr = selfLib.implementing.picked (exampleConfig { patroni = { }; } true) "database" "patroni";
      expected = true;
    };

    test-picked-none = {
      expr = selfLib.implementing.picked (exampleConfig null true) "database" "patroni";
      expected = false;
    };

    test-provides = {
      expr = selfLib.implementing.provides (exampleConfig { patroni = { }; } true) "database" "patroni";
      expected = true;
    };

    test-provided = {
      expr = selfLib.implementing.provided (exampleConfig { patroni = { }; } true) "database";
      expected = true;
    };

    test-provided-none = {
      expr = selfLib.implementing.provided (exampleConfig null true) "database";
      expected = false;
    };

    test-provided-without-machines = {
      expr = selfLib.implementing.provided (exampleConfig { patroni = { }; } false) "database";
      expected = false;
    };

    test-provides-without-machines = {
      expr = selfLib.implementing.provides (exampleConfig { patroni = { }; } false) "database" "patroni";
      expected = false;
    };

    test-follow = {
      expr =
        (selfLib.implementing.follow "database" "patroni" {
          config = exampleConfig { patroni = { }; } true;
        }).config.content.toh.services.patroni.enable.content;
      expected = true;
    };

    test-follow-off = {
      expr =
        (selfLib.implementing.follow "database" "patroni" {
          config = exampleConfig { patroni = { }; } false;
        }).config.condition;
      expected = false;
    };

    test-follow-none = {
      expr = builtins.attrNames (
        (selfLib.implementing.follow "database" "patroni" {
          config = exampleConfig null true;
        }).config.content.toh.services.patroni
      );
      expected = [ "enable" ];
    };
  };
}
