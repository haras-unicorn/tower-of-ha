{ selfLib, ... }:

{
  self.lib.test.testModules.contracts-git-forgejo = selfLib.test.contract.implementation {
    capability = "git";
    implementation = "forgejo";
    server = {
      toh.programs.cli.enable = true;
      toh.services.etcd.enable = true;
      toh.services.coredns.enable = true;
      toh.services.envoy.enable = true;
      toh.services.patroni.enable = true;
      toh.services.cephfs.enable = true;
      toh.services.garage.enable = true;
      toh.services.valkey.enable = true;
      toh.services.lldap.enable = true;
      toh.services.maddy.enable = true;
      toh.services.authelia.enable = true;
      toh.services.forgejo.enable = true;
    };
    # NOTE: the repositories are on CephFS and the rest is in Patroni, and
    # Forgejo is only healthy while its cache in Valkey answers
    test =
      { machines, ... }:
      {
        toh.test.contracts.git.redundant = builtins.concatStringsSep " && " [
          selfLib.test.redundant.patroni
          selfLib.test.redundant.cephfs
          (selfLib.test.redundant.valkey machines)
        ];
        toh.test.faults.failoverDelay = selfLib.test.failoverDelay.cephfs machines;
      };
  };

  self.lib.test.faultTests.contracts-git-forgejo = {
    toh.test.contracts.git = {
      enable = true;
      implementation.forgejo = { };
    };
  };

  # NOTE: a git app pushes a repository with a workflow over HTTPS, adds an
  # SSH key through the API and clones the repository back over SSH; the
  # workflow runs on the runners. A person of LLDAP logs in through Authelia
  # with a password and a TOTP and gets an account; the TOTP is made with the
  # storage CLI of Authelia, since a person added at runtime has no mailbox
  # for the code of the self-service registration
  self.nixosTests.services-forgejo = selfLib.test.makeNixosTest (
    { machineList, ... }:
    let
      first = (builtins.head machineList).toh.meta.machine.name;
    in
    {
      toh.test.tier = 1;
      toh.test.clusters.node = {
        amount = 3;
        module =
          {
            lib,
            config,
            pkgs,
            ...
          }:
          let
            git = config.toh.meta.git;
            user = git.users.tester;
            api = "${git.url}:${builtins.toString git.http.port}/api/v1";
            repository = "${user.name}/check";

            workflow = pkgs.writeText "check.yaml" (
              builtins.toJSON {
                on = [ "push" ];
                jobs.check = {
                  runs-on = "self-hosted";
                  steps = [ { run = "echo works"; } ];
                };
              }
            );

            credentials = pkgs.writeShellApplication {
              name = "forgejo-check-credentials";
              text = ''
                echo "username=${user.name}"
                echo "password=$(cat ${user.password})"
              '';
            };

            check = pkgs.writeShellApplication {
              name = "forgejo-check";
              runtimeInputs = [
                pkgs.git
                pkgs.openssh
                pkgs.curl
                pkgs.jq
              ];
              # NOTE: jq programs use $ for their own variables in single quotes
              excludeShellChecks = [ "SC2016" ];
              text = ''
                export HOME=/root
                export GIT_SSL_CAINFO=/etc/ssl/certs/ca-certificates.crt
                export GIT_SSH_COMMAND="ssh -i /root/key -p ${builtins.toString git.ssh.port} -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
                git config --global credential.helper ${lib.getExe credentials}
                git config --global user.name tester
                git config --global user.email tester@${config.toh.meta.email.domain}
                git config --global init.defaultBranch main
                work="$(mktemp -d)"
                cd "$work"

                case "$1" in
                  push)
                    git init --quiet pushed
                    mkdir -p pushed/.forgejo/workflows
                    cp ${workflow} pushed/.forgejo/workflows/check.yaml
                    echo works > pushed/value
                    git -C pushed add .
                    git -C pushed commit --quiet --message works
                    git -C pushed push --quiet ${git.url}:${builtins.toString git.http.port}/${repository}.git main
                    ;;
                  key)
                    rm -f /root/key /root/key.pub
                    ssh-keygen -q -t ed25519 -N "" -f /root/key
                    jq --null-input --rawfile key /root/key.pub '{ title: "check", key: $key }' \
                      | curl --silent --fail --user "${user.name}:$(cat ${user.password})" \
                        "${api}/user/keys" --json @-
                    ;;
                  clone)
                    git clone --quiet ${git.ssh.user}@${git.ssh.host}:${repository}.git cloned
                    cat cloned/value
                    ;;
                  run)
                    curl --silent --fail --user "${user.name}:$(cat ${user.password})" \
                      "${api}/repos/${repository}/actions/tasks" \
                      | jq --raw-output '.workflow_runs[0].status'
                    ;;
                  user)
                    curl --silent --fail --user "${user.name}:$(cat ${user.password})" \
                      "${api}/users/$2" | jq --raw-output '.login'
                    ;;
                esac
              '';
            };

            authelia = config.systemd.services."authelia-authelia";
            autheliaCommand = builtins.head (lib.toList authelia.serviceConfig.ExecStart);

            # NOTE: the command line and the environment of the unit, so the
            # CLI reads the same config and secrets as the service
            autheliaAdmin = pkgs.writeShellApplication {
              name = "authelia-admin";
              text = ''
                ${builtins.concatStringsSep "\n" (
                  lib.mapAttrsToList (name: value: "export ${name}=${lib.escapeShellArg value}") authelia.environment
                )}
                exec ${pkgs.util-linux}/bin/setpriv --reuid=authelia --regid=authelia --init-groups \
                  ${autheliaCommand} "$@"
              '';
            };

            login = pkgs.writeShellApplication {
              name = "forgejo-login";
              runtimeInputs = [
                pkgs.curl
                pkgs.jq
                pkgs.oath-toolkit
              ];
              # NOTE: jq programs use $ for their own variables in single quotes
              excludeShellChecks = [ "SC2016" ];
              text = ''
                forgejo=${git.url}
                auth=${config.toh.meta.oidc.baseUrl}
                auth="''${auth%/}"
                jar="$(mktemp)"

                fetch() {
                  curl --silent --show-error --cookie "$jar" --cookie-jar "$jar" "$@"
                }

                follow() {
                  fetch --output /dev/null --write-out '%{http_code} %{redirect_url}' "$1"
                }

                read -r code authorize <<<"$(follow "$forgejo/user/oauth2/forgejo")"
                echo "start: $code $authorize" >&2

                jq --null-input --arg user "$1" --arg password "$2" \
                  '{ username: $user, password: $password, keepMeLoggedIn: false }' \
                  | fetch --fail --json @- "$auth/api/firstfactor" >&2
                jq --null-input --arg token "$(oathtool --totp --base32 "$3")" \
                  '{ token: $token }' \
                  | fetch --fail --json @- "$auth/api/secondfactor/totp" >&2

                read -r code decision <<<"$(follow "$authorize")"
                echo "authorize: $code $decision" >&2

                callback="$decision"
                flow="$(sed -n 's/.*[?&]flow_id=\([^&]*\).*/\1/p' <<<"$decision")"
                if [ -n "$flow" ]; then
                  consent="$(jq --null-input --arg flow "$flow" \
                    '{ flow_id: $flow, client_id: "forgejo", consent: true, pre_configured: false }' \
                    | fetch --fail --json @- "$auth/api/oidc/consent")"
                  echo "consent: $consent" >&2
                  read -r code callback <<<"$(follow "$(jq --raw-output .data.redirect_uri <<<"$consent")")"
                  echo "decided: $code $callback" >&2
                fi

                read -r code landing <<<"$(follow "$callback")"
                echo "callback: $code $landing" >&2

                follow "$forgejo/user/settings"
              '';
            };
          in
          {
            toh.programs.cli.enable = true;
            toh.services.etcd.enable = true;
            toh.services.coredns.enable = true;
            toh.services.envoy.enable = true;
            toh.services.patroni.enable = true;
            toh.services.cephfs.enable = true;
            toh.services.garage.enable = true;
            toh.services.valkey.enable = true;
            toh.services.lldap.enable = true;
            toh.services.maddy.enable = true;
            toh.services.authelia.enable = true;
            toh.services.forgejo.enable = true;
            toh.services.forgejo.runner.enable = true;

            toh.meta.git.apps.tester = { };
            users.groups.tester = { };
            users.users.tester = {
              isSystemUser = true;
              group = "tester";
            };

            environment.systemPackages = [
              check
              autheliaAdmin
              login
            ];
          };
      };

      toh.test.commands.perNodeInCluster.node = [
        ''command_node.wait_until_succeeds("systemctl is-active toh-git-online.target", timeout=300)''
      ];

      toh.test.commands.suffix = ''
        ${first}.wait_until_succeeds("forgejo-check push", timeout=300)
        ${first}.wait_until_succeeds("forgejo-check key", timeout=60)
        output = ${first}.wait_until_succeeds("forgejo-check clone", timeout=60)
        assert output.strip() == "works", output

        status = ${first}.wait_until_succeeds(
          "forgejo-check run | grep -x -E 'success|failure'", timeout=300
        )
        assert status.strip() == "success", status

        ${first}.succeed(
          "toh ldap user add person personpass123 person@email.service.toh --display-name person"
        )
        secret = ${first}.wait_until_succeeds(
          "authelia-admin storage user totp generate person"
          " | grep -o 'secret=[A-Z2-7]*' | cut -d= -f2 | grep .",
          timeout=60,
        ).strip()
        status, output = ${first}.execute(f"forgejo-login person personpass123 {secret} 2>&1")
        # NOTE: an error of the callback shows only in the journals of the
        # machine that answered it, which may be any of them
        if not (status == 0 and output.splitlines()[-1].startswith("200")):
          for machine in machines:
            _, journal = machine.execute(
              "journalctl --no-pager --lines 60 --unit forgejo --unit authelia-authelia"
            )
            print(f"journal of {machine.name}:\n{journal}")
          raise AssertionError(output)
        output = ${first}.succeed("forgejo-check user person")
        assert output.strip() == "person", output
      '';
    }
  );
}
