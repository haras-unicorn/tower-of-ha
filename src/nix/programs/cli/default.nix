{ selfLib, ... }:

{
  self.nixosModules.programs-cli = {
    flake = true;
    value =
      {
        pkgs,
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.programs.cli;

        # NOTE: these were null in the meta of a machine of the cluster, and
        # stay null: the url of alerts, chat, git and metrics defaults to a
        # value of its own capability, and the read-only servers of the time
        # got a definition there, which failed the whole value each time
        nullCapabilities = [
          "alerts"
          "chat"
          "git"
          "metrics"
          "time"
        ];

        # NOTE: these capabilities were not there when the scripts of the CLI
        # got the capabilities of a machine from its meta, so the CLI leaves
        # them out, and the tests that build it stay the same until the
        # fourth pass (see todo.md)
        newCapabilities = [
          "actions"
          "alerts-chat"
          "leasing"
          "shell"
          "webchat"
        ];

        # NOTE: the scripts of the CLI read the capabilities of a machine in
        # its meta, where they were before toh.capabilities, so the CLI keeps
        # that shape and the tests that build it stay the same until the
        # fourth pass (see todo.md)
        #
        # NOTE: the KV databases of 2026-12-05 are left out like the ports
        # below
        metaCapabilities =
          capabilities:
          builtins.mapAttrs
            (
              _: capability:
              builtins.removeAttrs capability [
                "enable"
                "implementation"
                "databases"
              ]
            )
            (
              builtins.removeAttrs capabilities (
                nullCapabilities
                ++ newCapabilities
                ++ [
                  "dns"
                  "proxy"
                  "vpn"
                ]
              )
            )
          // {
            proxy = builtins.removeAttrs capabilities.proxy [ "implementation" ];
          }
          // lib.genAttrs nullCapabilities (_: null);

        # NOTE: the ports of 2026-12-05 are not in the meta the scripts of the
        # CLI got, so the CLI leaves them out, and the tests that build it stay
        # the same until the fourth pass (see todo.md)
        newMeta = [ "ports" ];

        machines = builtins.mapAttrs (
          _: machine:
          let
            attrs = builtins.removeAttrs machine [ "config" ];
          in
          attrs
          // {
            # NOTE: the meta of a machine holds the cluster, which holds the
            # machine again, so no walk of it ends; it only ever ended
            # because it ran into an option that no machine sets, and that
            # failed the whole value, so the cluster was always null here
            meta =
              builtins.mapAttrs
                (
                  name: value:
                  let
                    eval = builtins.tryEval (builtins.deepSeq value value);
                  in
                  if name != "cluster" && eval.success then eval.value else null
                )
                (
                  builtins.removeAttrs attrs.meta newMeta
                  // metaCapabilities machine.config.toh.capabilities
                  # NOTE: the backends of 2026-12-05 name their ports, which the
                  # scripts of the CLI never saw, so the CLI gets the numbers and
                  # the tests that build it stay the same until the fourth pass
                  # (see todo.md)
                  // {
                    backends = selfLib.capabilities.proxy.backendsOf machine;
                  }
                );
          }
        ) config.toh.meta.cluster.machines;

        cluster = {
          inherit machines;
          machineList = builtins.attrValues machines;
        };

        ageKeyPathsPerMachine = builtins.mapAttrs (
          _: machine: machine.config.toh.capabilities.secrets.files.age
        ) config.toh.meta.cluster.machines;
      in
      {
        options.toh.programs = {
          cli = {
            enable = lib.mkEnableOption "ToH CLI";

            parts = lib.mkOption {
              default = { };
              description = ''
                Parts of the CLI, joined in the order of their names. Services
                add their commands to the CLI here.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    runtimeInputs = lib.mkOption {
                      type = lib.types.listOf lib.types.package;
                      default = [ ];
                      description = "Packages the commands of the part run.";
                    };

                    text = lib.mkOption {
                      type = lib.types.str;
                      default = "";
                      description = "Nushell text of the part.";
                    };

                    textFile = lib.mkOption {
                      type = lib.types.nullOr lib.types.path;
                      default = null;
                      description = "Nushell file of the part.";
                    };

                    textDir = lib.mkOption {
                      type = lib.types.nullOr lib.types.path;
                      default = null;
                      description = "Directory whose `.nu` files are part of the part.";
                    };

                    textVariables = lib.mkOption {
                      type = lib.types.nullOr (lib.types.attrsOf lib.types.str);
                      default = null;
                      description = "Mustache variables the text of the part is rendered with.";
                    };
                  };
                }
              );
            };

            package = lib.mkOption {
              type = lib.types.package;
              readOnly = true;
              default = selfLib.programs.cli.makePackage pkgs (builtins.attrValues cfg.parts);
              defaultText = lib.literalMD "the CLI made from `toh.programs.cli.parts`";
              description = "The CLI package.";
            };
          };
        };

        config = lib.mkMerge [
          {
            toh.programs.cli.parts = {
              toh = selfLib.programs.cli.parts.toh;

              nixos = {
                runtimeInputs = [
                  pkgs.gum
                  pkgs.openbao
                  pkgs.tohPackages.flake-root
                  pkgs.openssh
                ];
                textDir = ./nixos;
                textVariables = builtins.mapAttrs (_: builtins.toJSON) {
                  TOH_SOURCE = config.toh.meta.source;
                  TOH_CLUSTER = cluster;
                  TOH_SECRETS = builtins.removeAttrs config.toh.capabilities.secrets [
                    "enable"
                    "implementation"
                  ];
                  TOH_AGE_KEY_PATHS_PER_MACHINE = ageKeyPathsPerMachine;
                };
              };
            };
          }
          (lib.mkIf cfg.enable {
            environment.systemPackages = [
              cfg.package
            ];
          })
        ];
      };
  };

  perSystem =
    { lib, pkgs, ... }:
    let
      package = selfLib.programs.cli.makePackage pkgs [ selfLib.programs.cli.parts.toh ];

      cliApp = {
        type = "app";
        program = lib.getExe package;
        meta.description = "ToH CLI";
      };
    in
    {
      packages.default = package;

      apps = {
        cli = cliApp;
        default = cliApp;
      };
    };
}
