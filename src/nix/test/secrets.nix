{ selfLib, inputs, ... }:

# NOTE: what makes the secrets of a test: cryl runs the steps of the modules
# when the test builds and makes the sops file of every machine from them;
# how a machine installs its secrets and orders its boot around them is in
# `src/nix/cluster/secrets/` and with the secret store, like on every cluster
{
  self.lib.test.testModules.secrets =
    { lib, ... }:
    {
      imports = [
        inputs.cryl.testModules.default
      ];

      config = {
        cryl.enable = true;

        cryl.extraArgs = [
          "--allow-script"
        ];

        defaults =
          { config, ... }:
          let
            # NOTE: sops carries what the machine installs, by its key in
            # the file, which is also the name of the file that its steps make
            sopsKeys = lib.unique (builtins.map (secret: secret.key) (builtins.attrValues config.sops.secrets));

            namesIn =
              value:
              if builtins.isString value then
                [ value ]
              else if builtins.isAttrs value then
                builtins.concatMap (name: [ name ] ++ namesIn value.${name}) (builtins.attrNames value)
              else if builtins.isList value then
                builtins.concatMap namesIn value
              else
                [ ];

            # NOTE: every string in the steps of the modules, which holds the
            # names of the files they make or bring, also in the text of a
            # script, and the age key; cryl only says that a file is missing
            # when the sops file is made, and not which one
            madeNames = [
              "age-private"
            ]
            ++ builtins.concatMap (definition: namesIn definition.steps) (
              builtins.concatLists (
                builtins.attrValues (builtins.removeAttrs config.cryl.machineSteps [ "sops" ])
              )
            );

            unmadeKeys = builtins.filter (
              key: !(builtins.any (made: lib.hasInfix key made) madeNames)
            ) sopsKeys;
          in
          {
            cryl.enable = true;

            assertions = [
              {
                assertion = unmadeKeys == [ ];
                message = "No step of cryl makes the file of these sops keys: ${builtins.concatStringsSep ", " unmadeKeys}";
              }
            ];

            # NOTE: after the steps of the modules, which make the files, also
            # the ones that use `mkAfter` to come after the files of their own
            # machine; keys of one priority run in alphabetical order, so
            # `mkAfter` here would run before `valkey-acl`
            cryl.machineSteps.sops = lib.mkOrder 2000 (
              inputs.cryl.lib.cryl.tests.sopsSteps (
                builtins.listToAttrs (
                  builtins.map (key: {
                    name = key;
                    value = key;
                  }) sopsKeys
                )
              )
            );

            # NOTE: the age key of the machine goes into its own sops file
            # too, which only a test needs, to decrypt the sops file by hand
            sops.secrets.${config.toh.capabilities.secrets.keys.age} = {
              owner = "root";
              group = "root";
              mode = selfLib.sops.modes.private;
            };
          };
      };
    };
}
