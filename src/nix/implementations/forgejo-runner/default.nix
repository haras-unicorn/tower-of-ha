{ selfLib, ... }:

{
  self.nixosModules.services-forgejo-runner = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.forgejo-runner;

        owner = "forgejo";
        group = "forgejo";

        stateDir = "/var/lib/forgejo-runner";
        configDir = "/run/forgejo-runner-config";
        configFile = "${configDir}/config.yaml";
        runnerFile = "${stateDir}/.runner";

        machineName = config.toh.meta.machine.name;
        machineList = builtins.filter (
          machine: machine.config.toh.services.forgejo-runner.enable
        ) config.toh.meta.cluster.machineList;

        forgejoUrl = selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.forgejo.endpoint { };

        secretPath = config.toh.meta.sops.secrets."forgejo-runner-secret".path;

        dbInstance = config.toh.capabilities.database.instances.forgejo;

        yamlFormat = pkgs.formats.yaml { };
        configTemplate = yamlFormat.generate "forgejo-runner-config" {
          log = {
            level = "info";
            job_level = "info";
          };
          runner = {
            file = runnerFile;
            capacity = 1;
            timeout = "3h";
            insecure = false;
            labels = [ "self-hosted:host" ];
          };
          # NOTE: the cache listens on random ports on every address, which
          # the firewall keeps closed, and jobs run on the host so they work
          # without it; turned off until it can be kept on localhost
          cache.enabled = false;
          host.workdir_parent = null;
          server.connections.forgejo = {
            url = forgejoUrl;
            uuid = "{{{TOH_FORGEJO_RUNNER_ID}}}";
            token = "{{{TOH_FORGEJO_RUNNER_SECRET}}}";
          };
        };

        forgejoRunner = selfLib.nushell.makeApplication pkgs {
          name = "forgejo-runner";
          runtimeInputs = [
            pkgs.usql
            pkgs.tohPackages.mustacheRenderer
          ];
          textFile = ./default.nu;
          textVariables = {
            TOH_FORGEJO_RUNNER_CONFIG_TEMPLATE = configTemplate;
            TOH_FORGEJO_RUNNER_CONFIG_PATH = configFile;
            TOH_FORGEJO_RUNNER_SECRET = secretPath;
            TOH_FORGEJO_RUNNER_MACHINE_NAME = machineName;
            TOH_FORGEJO_RUNNER_USER = owner;
            TOH_FORGEJO_RUNNER_GROUP = group;
            TOH_FORGEJO_RUNNER_DB_INSTANCE = builtins.toJSON dbInstance;
            TOH_FORGEJO_RUNNER_RETRIES = builtins.toJSON cfg.retries;
          };
        };
      in
      {
        imports = [ (selfLib.implementing.follow "actions" "forgejo-runner") ];

        options.toh.services.forgejo-runner = {
          enable = lib.mkEnableOption "Forgejo Actions runner";

          retries = selfLib.nushell.retriesOption;

          hostPackages = lib.mkOption {
            type = lib.types.listOf lib.types.package;
            default = [
              pkgs.bash
              pkgs.coreutils
              pkgs.curl
              pkgs.gawk
              pkgs.gitMinimal
              pkgs.gnused
              pkgs.nodejs
            ];
            defaultText = lib.literalExpression "[ pkgs.bash pkgs.coreutils pkgs.curl pkgs.gawk pkgs.gitMinimal pkgs.gnused pkgs.nodejs ]";
            description = ''
              Packages on the path of the jobs, which run on the host: a shell
              for the run steps and Node.js for JavaScript actions.
            '';
          };
        };

        config = lib.mkIf cfg.enable {
          systemd.tmpfiles.rules = [
            "d /run/forgejo-runner-config 0750 ${owner} ${group} -"
          ];

          systemd.services.forgejo-runner-config = {
            path = [ forgejoRunner ];
            script = "forgejo-runner";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              User = owner;
              Group = group;
            };
          };

          systemd.services.forgejo-runner = selfLib.systemd.dependsOn [ "forgejo-runner-config.service" ] // {
            description = "Forgejo Actions Runner";
            path = cfg.hostPackages;
            environment = {
              HOME = stateDir;
            };
            serviceConfig = {
              ExecStart = "${lib.getExe pkgs.forgejo-runner} daemon --config ${configFile}";
              User = owner;
              Group = group;
              StateDirectory = builtins.baseNameOf stateDir;
              WorkingDirectory = stateDir;
              Restart = "on-failure";
              RestartSec = 5;
            };
            unitConfig = {
              ConditionPathExists = configFile;
              StartLimitBurst = 10;
              StartLimitIntervalSec = 0;
            };
          };

          systemd.targets.toh-git-online = selfLib.systemd.boundTo [
            "forgejo-runner-config.service"
            "forgejo-runner.service"
          ];

          toh.meta.sops.secrets."forgejo-runner-secret" = {
            inherit owner group;
            mode = "0400";
          };

          toh.meta.cryl.machine = [
            {
              "forgejo-runner" = {
                generations = [
                  {
                    generator = "copy";
                    arguments = {
                      from = "cluster/forgejo-runner-machine-${machineName}-secret";
                      to = "forgejo-runner-secret";
                    };
                  }
                ];
              };
            }
          ];

          toh.meta.cryl.cluster = [
            {
              "forgejo-runners" = {
                generations = builtins.map (machine: {
                  generator = "script";
                  arguments = {
                    name = "forgejo-runner-machine-${machine.name}-secret-script";
                    text = ''
                      openssl rand -hex 20
                        | str trim
                        | save -f forgejo-runner-machine-${machine.name}-secret
                    '';
                  };
                }) machineList;
              };
            }
          ];

          toh.services.forgejo.createUserGroup = true;
        };
      };
  };
}
