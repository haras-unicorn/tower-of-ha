{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-s3 =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.contracts.s3;

      app = selfLib.test.contract.app;
      object = "s3://${app}/value";
      value = "works";

      # NOTE: a second app on the client, whose key may not reach the bucket
      # of the first, nor the key of the first its bucket; its secrets belong
      # to the user of the first, so one client runs both
      otherApp = "${app}-other";
      otherObject = "s3://${otherApp}/value";

      clientMeta = machines.client.toh.meta;
      clientCapabilities = machines.client.toh.capabilities;
      host = clientCapabilities.s3.host;

      failover = selfLib.test.contract.failover {
        inherit cfg machines;
        write = ''lambda value: f"echo {value} | contract-s3 put - s3://${app}/{value}"'';
        holds = ''lambda value: f"contract-s3 get s3://${app}/{value} - | grep -x {value}"'';
      };
    in
    {
      options.toh.test.contracts.s3 = selfLib.test.contract.options "s3";

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          (selfLib.test.contract.cliServer "s3")
          (selfLib.test.contract.base {
            inherit cfg;
            kind = config.toh.test.kind;
            names.${host} = clientMeta.relays;
            client =
              { config, pkgs, ... }:
              let
                s3 = config.toh.capabilities.s3;
                address = "${s3.host}:${builtins.toString s3.port}";

                clients.s3 =
                  { name, bucket }:
                  pkgs.writeShellApplication {
                    inherit name;
                    runtimeInputs = [
                      pkgs.s3cmd
                      pkgs.util-linux
                    ];
                    text = ''
                      AWS_ACCESS_KEY_ID="$(cat ${bucket.keyId})" \
                        AWS_SECRET_ACCESS_KEY="$(cat ${bucket.secretKey})" \
                        exec setpriv --reuid=${app} --regid=${app} --init-groups \
                        s3cmd --ssl \
                        --host=${address} \
                        --host-bucket=${address} \
                        --region=${s3.region} \
                        "$@"
                    '';
                  };
              in
              {
                toh.capabilities.s3.apps.${app} = { };
                toh.capabilities.s3.apps.${otherApp} = {
                  user = app;
                  group = app;
                };

                toh.programs.pki.installCa = true;

                environment.systemPackages = [
                  (clients.${s3.protocol} {
                    name = "contract-s3";
                    bucket = s3.buckets.${app};
                  })
                  (clients.${s3.protocol} {
                    name = "contract-s3-other";
                    bucket = s3.buckets.${otherApp};
                  })
                ];
              };
          })
          {
            toh.test.commands.suffix = ''
              client.wait_until_succeeds("echo ${value} | contract-s3 put - ${object}", timeout=WAIT_STACK)
              client.wait_until_succeeds("contract-s3 get ${object} - | grep -qx ${value}", timeout=WAIT_UP)
              client.wait_until_succeeds("echo ${value} | contract-s3-other put - ${otherObject}", timeout=WAIT_UP)
              client.fail("contract-s3-other get ${object} -")
              client.fail("echo ${value} | contract-s3-other put - ${object}")
              client.fail("contract-s3-other ls s3://${app}")
              client.fail("contract-s3 get ${otherObject} -")
              client.fail("contract-s3 ls s3://${otherApp}")

              ${selfLib.test.contract.cli {
                inherit machines;
                capability = "s3";
                arguments = "ls";
                secret = "accessKey";
              }}

              ${failover}
            '';
          }
        ]
      );
    };
}
