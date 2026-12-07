{ selfLib, ... }:

{
  self.lib.test.testModules.s3 =
    {
      lib,
      config,
      ...
    }:
    let
      testConfig = config;

      getPort =
        address:
        lib.toInt (builtins.elemAt (builtins.filter builtins.isString (builtins.split ":" address)) 1);
    in
    {
      options.toh.test = {
        s3 = {
          enable = lib.mkEnableOption "S3 test server (MinIO)";
          accessKey = lib.mkOption {
            type = lib.types.str;
            default = "minioadmin";
            description = "MinIO access key (root user)";
          };
          secretKey = lib.mkOption {
            type = lib.types.str;
            default = "minioadmin";
            description = "MinIO secret key (root password)";
          };
          buckets = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "List of bucket names to create automatically";
          };
        };
      };

      config = lib.mkIf testConfig.toh.test.s3.enable (
        lib.mkMerge [
          {
            toh.test.commands.prefix = lib.mkBefore ''
              s3.wait_for_unit("toh-test-s3-online.target", timeout=WAIT_UNIT)
            '';
          }
          (selfLib.test.ofKind testConfig.toh.test.kind {
            s3 =
              {
                config,
                pkgs,
                lib,
                ...
              }:
              {
                services.minio = {
                  enable = true;
                  rootCredentialsFile = pkgs.writeText "minio-credentials" ''
                    MINIO_ROOT_USER=${testConfig.toh.test.s3.accessKey}
                    MINIO_ROOT_PASSWORD=${testConfig.toh.test.s3.secretKey}
                  '';
                };

                networking.firewall.allowedTCPPorts = [
                  (getPort config.services.minio.listenAddress)
                  (getPort config.services.minio.consoleAddress)
                ];

                toh.meta.ports.tcp.register = {
                  ${builtins.toString (getPort config.services.minio.listenAddress)} = "test-s3";
                  ${builtins.toString (getPort config.services.minio.consoleAddress)} = "test-s3-console";
                };

                systemd.services.minio-bucket-init = lib.mkIf (testConfig.toh.test.s3.buckets != [ ]) (
                  selfLib.systemd.dependsOn [ "minio.service" ]
                  // {
                    description = "Initialize MinIO buckets";
                    wantedBy = [ "multi-user.target" ];
                    serviceConfig = {
                      Type = "oneshot";
                    };
                    environment = {
                      MC_HOST_local =
                        "http://${testConfig.toh.test.s3.accessKey}"
                        + ":${testConfig.toh.test.s3.secretKey}"
                        + "@localhost"
                        + ":${builtins.toString (getPort config.services.minio.listenAddress)}";
                    };
                    path = [ pkgs.minio-client ];
                    script = ''
                      for i in {1..30}; do
                        if mc ls local 2>/dev/null; then
                          break
                        fi
                        echo "Waiting for MinIO to be ready..."
                        sleep 1
                      done

                      ${lib.concatMapStrings (bucket: ''
                        echo "Creating bucket: ${bucket}"
                        mc mb --ignore-existing local/${bucket}
                      '') testConfig.toh.test.s3.buckets}

                      echo "Bucket initialization complete"
                    '';
                  }
                );

                systemd.targets.toh-test-s3-online = {
                  description = "ToH test S3 initialized";
                  requires = lib.mkMerge [
                    (lib.mkIf (testConfig.toh.test.s3.buckets != [ ]) [ "minio-bucket-init.service" ])
                    (lib.mkIf (testConfig.toh.test.s3.buckets == [ ]) [ "minio.service" ])
                  ];
                  after = lib.mkMerge [
                    (lib.mkIf (testConfig.toh.test.s3.buckets != [ ]) [ "minio-bucket-init.service" ])
                    (lib.mkIf (testConfig.toh.test.s3.buckets == [ ]) [ "minio.service" ])
                  ];
                  wantedBy = [ "multi-user.target" ];
                };
              };
          })
        ]
      );
    };
}
