{ selfLib, ... }:

{
  self.nixosModules.programs-pki = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.programs.pki;
      in
      {
        options.toh.programs = {
          pki = {
            installCa = lib.mkEnableOption "ToH PKI SSL CA installation";
            generateCa = lib.mkEnableOption "ToH PKI SSL CA generation";
          };
        };

        config = lib.mkMerge [
          {
            environment.systemPackages = [
              pkgs.openssl
            ];
          }
          (lib.mkIf cfg.installCa {
            toh.programs.pki.generateCa = true;

            security.pki.certificatePaths = [ config.sops.secrets."openssl-ca-public".path ];
            security.pki.buildWithService = true;

            sops.secrets."openssl-ca-public" = {
              owner = "root";
              group = "root";
              mode = selfLib.sops.modes.public;
            };
          })
          (lib.mkIf cfg.generateCa {
            cryl.machineSteps.openssl = [
              (selfLib.cryl.fromRun {
                "openssl-ca-public" = "openssl-ca-public";
              })
            ];

            # NOTE: before every other step of the run, which sign with the CA;
            # the others are `mkBefore`, so 400 puts the CA ahead of them; the
            # CA is classical because Envoy cannot check an ML-DSA one yet
            cryl.runSteps.openssl = lib.mkOrder 400 [
              {
                step = "tls-root";
                algorithm = selfLib.programs.pki.algorithms.classical;
                common_name = "toh";
                organization = "ToH";
                config = "openssl-ca-config";
                private = "openssl-ca-private";
                public = "openssl-ca-public";
              }
              # NOTE: cryl has no step for hex yet, so the serial is a pin;
              # its decimal digits are valid hex too
              {
                step = "pin";
                name = "openssl-ca-serial-pin";
              }
              {
                step = "mustache";
                name = "openssl-ca-serial";
                listing = {
                  type = "map";
                  value = {
                    OPENSSL_CA_SERIAL_PIN = "openssl-ca-serial-pin";
                  };
                };
                template = "{{OPENSSL_CA_SERIAL_PIN}}\n";
              }
            ];
          })
        ];
      };
  };
}
