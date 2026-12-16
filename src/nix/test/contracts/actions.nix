{ selfLib, ... }:

# NOTE: the client pushes a repository with a workflow to the git capability
# and waits until a runner ran it; the runners serve no one but the git
# capability, so the contract asks the API of Forgejo, the only git that
# runners of actions work with, how the run went

{
  self.lib.test.testModules.contracts-actions =
    {
      lib,
      config,
      machines,
      ...
    }:
    let
      cfg = config.toh.test.contracts.actions;

      app = selfLib.test.contract.app;

      clientMeta = machines.client.toh.meta;
      git = machines.client.toh.capabilities.git;
    in
    {
      options.toh.test.contracts.actions = selfLib.test.contract.options "actions";

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          (selfLib.test.contract.base {
            inherit cfg;
            kind = config.toh.test.kind;
            names.${git.http.host} = clientMeta.relays;
            client =
              { config, pkgs, ... }:
              let
                git = config.toh.capabilities.git;
                user = git.users.${app};
                base = "${git.url}:${builtins.toString git.http.port}";
                repository = "${user.name}/${app}";

                workflow = pkgs.writeText "contract.yaml" (
                  builtins.toJSON {
                    on = [ "push" ];
                    jobs.contract = {
                      runs-on = "self-hosted";
                      steps = [ { run = "echo works"; } ];
                    };
                  }
                );

                credentials = pkgs.writeShellApplication {
                  name = "contract-actions-credentials";
                  text = ''
                    echo "username=${user.name}"
                    echo "password=$(cat ${user.password})"
                  '';
                };

                run = pkgs.writeShellApplication {
                  name = "contract-actions-run";
                  runtimeInputs = [
                    pkgs.git
                    pkgs.curl
                    pkgs.jq
                  ];
                  text = ''
                    HOME="$(mktemp -d)"
                    export HOME
                    export GIT_SSL_CAINFO=/etc/ssl/certs/ca-certificates.crt
                    git config --global credential.helper ${lib.getExe credentials}
                    git config --global user.name ${app}
                    git config --global user.email ${app}@${config.toh.capabilities.email.domain}
                    git config --global init.defaultBranch main
                    cd "$HOME"

                    case "$1" in
                      push)
                        git init --quiet pushed
                        mkdir -p pushed/.forgejo/workflows
                        cp ${workflow} pushed/.forgejo/workflows/contract.yaml
                        git -C pushed add .
                        git -C pushed commit --quiet --message works
                        git -C pushed push --quiet ${base}/${repository}.git main
                        ;;
                      status)
                        curl --silent --fail --user "${user.name}:$(cat ${user.password})" \
                          "${base}/api/v1/repos/${repository}/actions/tasks" \
                          | jq --raw-output '.workflow_runs[0].status'
                        ;;
                    esac
                  '';
                };

                contract = pkgs.writeShellApplication {
                  name = "contract-actions";
                  runtimeInputs = [ pkgs.util-linux ];
                  text = ''
                    exec setpriv --reuid=${app} --regid=${app} --init-groups \
                      ${lib.getExe run} "$@"
                  '';
                };
              in
              {
                toh.capabilities.git.apps.${app} = { };

                toh.programs.pki.installCa = true;

                toh.programs.cli.enable = true;

                environment.systemPackages = [ contract ];
              };
          })
          {
            toh.test.commands.suffix = ''
              client.wait_until_succeeds("contract-actions push", timeout=WAIT_STACK)
              contract_status = client.wait_until_succeeds(
                "contract-actions status | grep -x -E 'success|failure'", timeout=WAIT_STACK
              )
              assert contract_status.strip() == "success", contract_status

              ${selfLib.test.contract.cli {
                inherit machines;
                capability = "git";
                command = "actions";
                arguments = "--repository ${git.users.${app}.name}/${app}";
                server = "client";
              }}
            '';
          }
        ]
      );
    };
}
