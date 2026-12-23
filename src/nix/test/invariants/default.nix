# NOTE: every test checks the invariants of the design that can be checked on
# its machines: the ones about the nix code before it runs, the ones about the
# running machines after its own commands, when its services are up

{ selfLib, ... }:

{
  self.lib.test.testModules.invariants =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.invariants;

      firewallOf =
        machine:
        let
          firewall = machine.networking.firewall;

          rules = [ firewall ] ++ builtins.attrValues firewall.interfaces;

          rangesOf =
            name:
            builtins.map (range: [
              range.from
              range.to
            ]) (builtins.concatMap (rule: rule.${name}) rules);
        in
        {
          tcp = builtins.concatMap (rule: rule.allowedTCPPorts) rules;
          udp = builtins.concatMap (rule: rule.allowedUDPPorts) rules;
          tcpRanges = rangesOf "allowedTCPPortRanges";
          udpRanges = rangesOf "allowedUDPPortRanges";
          inherit (machine.toh.meta.network) holePunchers;
        };

      privateOf =
        machine:
        lib.filterAttrs (_: secret: !(selfLib.sops.isPublic secret)) (
          machine.sops.secrets // machine.sops.templates
        );

      secretPathsOf =
        machine: builtins.map (secret: secret.path) (builtins.attrValues (privateOf machine));

      # NOTE: cryl renders some secrets from mustache templates, and the
      # lines of a template are config that the store holds too
      templateLinesOf =
        machine:
        builtins.listToAttrs (
          builtins.concatMap
            (
              step:
              lib.optional (step.step == "mustache") {
                inherit (step) name;
                value = builtins.map lib.trim (lib.splitString "\n" step.template);
              }
            )
            (
              builtins.concatMap (definition: definition.steps) (
                builtins.concatLists (builtins.attrValues machine.cryl.machineSteps)
              )
            )
        );

      # NOTE: sops templates are left out, because the rest of a template is
      # config that the store holds too
      privateSecretsOf =
        machine:
        let
          templateLines = templateLinesOf machine;
        in
        builtins.map
          (secret: {
            inherit (secret) path;
            template = templateLines.${secret.key} or [ ];
          })
          (
            builtins.attrValues (
              lib.filterAttrs (_: secret: !(selfLib.sops.isPublic secret)) machine.sops.secrets
            )
          );

      sopsKeysOf =
        machine:
        builtins.map (secret: secret.key) (
          builtins.filter (secret: secret.sopsFile == machine.sops.defaultSopsFile) (
            builtins.attrValues machine.sops.secrets
          )
        );

      publicKeysOf =
        machine:
        builtins.map (secret: secret.key) (
          builtins.attrValues (lib.filterAttrs (_: selfLib.sops.isPublic) machine.sops.secrets)
        );

      othersKeysOf =
        name: machine:
        let
          public = builtins.concatMap publicKeysOf (builtins.attrValues machines);
        in
        lib.subtractLists (sopsKeysOf machine ++ public) (
          builtins.concatMap sopsKeysOf (builtins.attrValues (builtins.removeAttrs machines [ name ]))
        );

      closure = config.hostPkgs.closureInfo {
        rootPaths = lib.mapAttrsToList (_: machine: machine.system.build.toplevel) machines;
      };

      # NOTE: only what an enabled check reads, because a test that turns a
      # check off may have machines without what it reads, like cryl
      machineSettings =
        name: machine:
        lib.optionalAttrs cfg.secrets.enable {
          secretPaths = secretPathsOf machine;
        }
        // lib.optionalAttrs cfg.ports.enable {
          firewall = firewallOf machine;
        }
        // lib.optionalAttrs cfg.sops.enable {
          secrets = privateSecretsOf machine;
        }
        // lib.optionalAttrs cfg.leastPrivilege.enable {
          sopsFile = machine.sops.defaultSopsFile;
          keys = sopsKeysOf machine;
          others = othersKeysOf name machine;
        };

      settings = {
        checks = cfg;
        machines = builtins.mapAttrs machineSettings machines;
      }
      // lib.optionalAttrs cfg.sops.enable {
        storePaths = "${closure}/store-paths";
        sopsPackage = "${config.cryl.sops.package}";
      }
      // lib.optionalAttrs cfg.tls.enable {
        openssl = lib.getExe config.hostPkgs.openssl;
      };

      # NOTE: the test driver names the python variable of a machine like
      # the machine, with dashes and dots turned into underscores
      pythonName = builtins.replaceStrings [ "-" "." ] [ "_" "_" ];

      machinesByName = builtins.concatStringsSep ", " (
        lib.mapAttrsToList (name: _: "\"${name}\": ${pythonName name}") machines
      );
    in
    {
      options.toh.test.invariants = {
        free.enable = (lib.mkEnableOption "the check that nixpkgs refuses unfree packages") // {
          default = true;
        };

        secrets.enable = (lib.mkEnableOption "the check that no secret is open to other users") // {
          default = true;
        };

        ports.enable =
          (lib.mkEnableOption "the check that every port open to the network is open in the firewall")
          // {
            default = true;
          };

        sops = {
          enable = (lib.mkEnableOption "the check that secrets live only in sops") // {
            default = true;
          };

          minimumLength = lib.mkOption {
            type = lib.types.ints.positive;
            default = 16;
            description = ''
              The length a line of a secret needs before the check looks for
              it in the store, because shorter lines turn up by chance
            '';
          };
        };

        leastPrivilege = {
          enable =
            (lib.mkEnableOption "the check that the sops file of a machine holds only what it uses")
            // {
              default = true;
            };

          strict = lib.mkEnableOption ''
            failing the test on what the machine made on its way to its own
            secrets, and not only showing it in the log; a secret of another
            machine always fails it
          '';
        };

        tls = {
          enable = (lib.mkEnableOption "the check that every port open to the network speaks TLS") // {
            default = true;
          };

          strict = lib.mkEnableOption "failing the test on a port without TLS, and not only showing it in the log";

          timeout = lib.mkOption {
            type = lib.types.ints.positive;
            default = 5;
            description = "Seconds the check gives a port to answer a TLS handshake";
          };
        };
      };

      config = {
        defaults =
          { config, pkgs, ... }:
          let
            # NOTE: what the machine sets, because nixpkgs may give the
            # predicate and the lists defaults of its own
            nixpkgsSettings = config.nixpkgs.config;

            secrets = lib.mapAttrsToList (name: secret: {
              inherit name;
              inherit (secret) mode;
            }) (config.sops.secrets // config.sops.templates);

            # NOTE: the last digit of a mode is what every other user may do;
            # a file that they may read is public, like a certificate, and
            # has the mode of a public file, and any other mode that lets
            # them in is a mistake
            openToOthers =
              secret:
              lib.last (lib.stringToCharacters secret.mode) != "0" && secret.mode != selfLib.sops.modes.public;
          in
          {
            assertions = [
              {
                assertion =
                  !cfg.free.enable
                  || !(
                    (pkgs.config.allowUnfree or false)
                    || nixpkgsSettings ? allowUnfreePredicate
                    || nixpkgsSettings ? allowlistedLicenses
                    || nixpkgsSettings ? whitelistedLicenses
                  );
                message = ''
                  Invariant 1: nixpkgs of ${config.toh.meta.machine.name} lets unfree
                  packages through.
                '';
              }
              {
                assertion = !cfg.secrets.enable || !(builtins.any openToOthers secrets);
                message = ''
                  Secret permissions: other users may use these secrets on
                  ${config.toh.meta.machine.name}, without the mode of a public
                  file: ${
                    builtins.concatStringsSep ", " (
                      builtins.map (secret: "${secret.name} (${secret.mode})") (builtins.filter openToOthers secrets)
                    )
                  }.
                '';
              }
            ];
          };

        toh.test.commands.checks = [
          (config.hostPkgs.harasPackages.renderMustacheText {
            name = "toh-test-invariants";
            text = builtins.readFile ./invariants.py;
            vars.TOH_INVARIANT_SETTINGS = builtins.toJSON settings;
          })
          "invariant_check({ ${machinesByName} })"
        ];
      };
    };
}
