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

            security.pki.certificatePaths = [ config.toh.meta.sops.secrets."openssl-ca-public".path ];
            security.pki.buildWithService = true;

            toh.meta.sops.secrets."openssl-ca-public" = {
              owner = "root";
              group = "root";
              public = true;
            };
          })
          (lib.mkIf cfg.generateCa {
            toh.meta.cryl.machine = [
              {
                openssl = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/openssl-ca-public";
                        to = "openssl-ca-public";
                      };
                    }
                  ];
                };
              }
            ];

            toh.meta.cryl.cluster = lib.mkBefore [
              {
                openssl = {
                  generations = [
                    {
                      generator = "tls-root";
                      arguments = {
                        common_name = "toh";
                        organization = "ToH";
                        config = "openssl-ca-config";
                        private = "openssl-ca-private";
                        public = "openssl-ca-public";
                      };
                    }
                    # NOTE: cryl has no generator for hex yet, so the serial
                    # is a pin; its decimal digits are valid hex too
                    {
                      generator = "pin";
                      arguments = {
                        name = "openssl-ca-serial-pin";
                      };
                    }
                    {
                      generator = "mustache";
                      arguments = {
                        name = "openssl-ca-serial";
                        listing = {
                          type = "map";
                          value = {
                            OPENSSL_CA_SERIAL_PIN = "openssl-ca-serial-pin";
                          };
                        };
                        template = "{{OPENSSL_CA_SERIAL_PIN}}\n";
                      };
                    }
                  ];
                };
              }
            ];
          })
        ];
      };
  };
}
