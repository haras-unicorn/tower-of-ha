{ selfLib, ... }:

# NOTE: a second client, the reader, reads what the client wrote, so the share
# has to be shared: a directory on one machine cannot pass; the password goes
# to smbclient in the environment and not on the command line

{
  self.lib.test.testModules.contracts-share =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.contracts.share;

      kind = config.toh.test.kind;

      app = selfLib.test.contract.app;
      value = "works";

      clientMeta = machines.client.toh.meta;
      clientCapabilities = machines.client.toh.capabilities;

      # NOTE: a file counts once smbclient put it, and every value is a file
      # of its own
      failover = selfLib.test.contract.failover {
        inherit cfg machines;
        write = ''lambda value: f"contract-share write-value {value}"'';
        holds = ''lambda value: f"contract-share read-value {value} | grep -x {value}"'';
        reader = "reader";
      };

      client =
        { config, pkgs, ... }:
        let
          share = config.toh.capabilities.share;
          entry = share.shares.${app};

          run = pkgs.writeShellApplication {
            name = "contract-share-run";
            runtimeInputs = [
              pkgs.samba
              pkgs.coreutils
            ];
            text = ''
              PASSWD="$(cat ${entry.password})"
              export PASSWD
              HOME="$(mktemp -d)"
              export HOME
              cd "$HOME"

              smb() {
                smbclient "//${share.host}/${entry.name}" \
                  -p ${builtins.toString share.port} -U ${entry.user} -c "$1"
              }

              case "$1" in
                write)
                  echo ${value} > value
                  smb 'put value'
                  ;;
                read)
                  smb 'get value' >/dev/null
                  cat value
                  ;;
                write-value)
                  echo "$2" > "$2"
                  smb "put $2"
                  ;;
                read-value)
                  smb "get $2" >/dev/null
                  cat "$2"
                  ;;
              esac
            '';
          };

          contract = pkgs.writeShellApplication {
            name = "contract-share";
            runtimeInputs = [ pkgs.util-linux ];
            text = ''
              exec setpriv --reuid=${app} --regid=${app} --init-groups \
                ${lib.getExe run} "$@"
            '';
          };
        in
        {
          toh.capabilities.share.apps.${app} = { };

          toh.programs.cli.enable = true;

          environment.systemPackages = [ contract ];
        };
    in
    {
      options.toh.test.contracts.share = selfLib.test.contract.options "share";

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          (selfLib.test.contract.base {
            inherit cfg kind client;
            names.${clientCapabilities.share.host} = clientMeta.relays;
          })
          (selfLib.test.ofKind kind {
            reader = selfLib.test.contract.clientModule client;
          })
          {
            toh.test.commands.suffix = ''
              client.wait_until_succeeds("contract-share write", timeout=WAIT_STACK)
              reader.wait_until_succeeds("contract-share read | grep -qx ${value}", timeout=WAIT_UP)

              ${selfLib.test.contract.cli {
                inherit machines;
                capability = "share";
                arguments = "ls";
                server = "client";
              }}

              ${failover}
            '';
          }
        ]
      );
    };
}
