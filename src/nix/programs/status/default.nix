{ selfLib, ... }:

{
  self.nixosModules.programs-status = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.programs.status;

        toAttrs = selfLib.endpoints.endpoint.toAttrs;

        # NOTE: the same reading of a health check as the proxy's, so that the
        # CLI finds a copy healthy when the proxy does
        checkOf =
          name: backend:
          let
            health = toAttrs backend.health.endpoint;
            packets = health.packets or [ ];
          in
          {
            backend = name;
            inherit (health) protocol host port;
            tls = if health ? ssl then health.ssl else health.protocol == "https";
            path = "/" + lib.removePrefix "/" (if (health.path or null) != null then health.path else "");
            method = health.method or "GET";
            status = health.status or 200;
            send = builtins.concatStringsSep "" (
              builtins.filter (send: send != null) (builtins.map (packet: packet.send) packets)
            );
            expect = builtins.filter (expect: expect != null) (builtins.map (packet: packet.expect) packets);
          };

        checksOf =
          machine:
          lib.mapAttrsToList checkOf (
            lib.filterAttrs (_: backend: backend.health.endpoint != null) (
              selfLib.capabilities.proxy.backendsOf machine
            )
          );

        machines = builtins.mapAttrs (_: machine: {
          address = machine.meta.network.ip;
          user = machine.config.toh.meta.user.user;
          checks = checksOf machine;
        }) config.toh.meta.cluster.machines;

        alerts =
          if selfLib.implementing.provided config "alerts" then config.toh.capabilities.alerts.url else null;
      in
      {
        options.toh.programs.status = {
          timeout = lib.mkOption {
            type = lib.types.ints.positive;
            default = config.toh.programs.cli.timeout;
            defaultText = lib.literalExpression "config.toh.programs.cli.timeout";
            description = ''
              Seconds `toh status` waits for a machine or a health check to
              answer before it counts it as down.
            '';
          };
        };

        config = lib.mkMerge [
          {
            # NOTE: some health checks speak TLS and want a certificate of the
            # client, like the proxy shows them its own, so the CLI has one
            # from the CA of the cluster; it names only itself, because cryl
            # makes no certificate without a name in it
            toh.programs.pki.generateCa = true;

            toh.meta.cryl.cluster = [
              {
                toh-cli-certificate = {
                  generations = [
                    (selfLib.programs.pki.tlsLeaf {
                      name = "toh-cli";
                      commonName = "toh-cli";
                      sans = [ "toh-cli" ];
                      inCluster = true;
                    })
                  ];
                };
              }
            ];
          }
          # NOTE: on a machine, the CLI runs as the user of the cluster and
          # reads its secrets from sops, so that user owns its certificate;
          # the CA it checks the others against is public
          (lib.mkIf config.toh.programs.cli.enable {
            toh.programs.pki.installCa = true;

            toh.meta.sops.secrets = selfLib.programs.pki.sopsSecrets {
              name = "toh-cli";
              attrs = {
                owner = config.toh.meta.user.user;
              };
            };

            toh.meta.cryl.machine = [
              {
                toh-cli-certificate = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/toh-cli-public";
                        to = "toh-cli-public";
                      };
                    }
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/toh-cli-private";
                        to = "toh-cli-private";
                      };
                    }
                  ];
                };
              }
            ];
          })
          (lib.mkIf (selfLib.implementing.provided config "shell") {
            toh.programs.cli.parts.status = {
              runtimeInputs = [
                pkgs.openssh
                pkgs.curl
                pkgs.socat
              ];
              textFile = ./cli.nu;
              outputDir = ./output;
              textVariables = {
                TOH_CLI_STATUS = builtins.toJSON {
                  inherit (config.toh.capabilities.shell) port;
                  inherit (cfg) timeout;
                  inherit machines;
                  inherit alerts;
                  keys = {
                    ca = selfLib.programs.pki.authority;
                    public = "toh-cli-public";
                    private = "toh-cli-private";
                  };
                };
              };
            };
          })
        ];
      };
  };
}
