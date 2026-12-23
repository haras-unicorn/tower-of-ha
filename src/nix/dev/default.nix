{ self, selfLib, ... }:

{
  self.devShells.default = {
    flake = true;

    value =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        yaml = pkgs.formats.yaml { };

        toml = pkgs.formats.toml { };

        json = pkgs.formats.json { };

        prettierConfig = yaml.generate "prettier.yaml" {
          printWidth = 80;
          tabWidth = 2;
          useTabs = false;
          trailingComma = "all";
          endOfLine = "lf";
          proseWrap = "always";
        };

        markdownlintConfig = json.generate "markdownlint.json" {
          "$schema" =
            "https://raw.githubusercontent.com/DavidAnson/markdownlint/main/schema/markdownlint-config-schema.json";
        };

        helixServers = lib.mapAttrs (
          _: server:
          {
            inherit (server) command;
          }
          // lib.optionalAttrs (server.arguments != [ ]) {
            args = server.arguments;
          }
          // lib.optionalAttrs (server.config != { }) {
            inherit (server) config;
          }
        ) config.languages.servers;

        helixLanguages = lib.mapAttrsToList (
          name: language:
          {
            inherit name;
            auto-format = language.auto-format;
          }
          // lib.optionalAttrs (language.servers != [ ]) {
            language-servers = language.servers;
          }
          // lib.optionalAttrs (language.formatter != null) {
            formatter = {
              inherit (language.formatter) command;
            }
            // lib.optionalAttrs (language.formatter.arguments != [ ]) {
              args = language.formatter.arguments;
            };
          }
        ) config.languages.languages;

        helixLanguagesToml = toml.generate "languages.toml" (
          lib.optionalAttrs (helixServers != { }) {
            language-server = helixServers;
          }
          // lib.optionalAttrs (helixLanguages != [ ]) {
            language = helixLanguages;
          }
        );

        # NOTE: ruff does not read the editorconfig, so it gets its values
        ruffSettings = [
          "--config"
          "indent-width = 2"
          "--config"
          "line-length = 80"
        ];

        nixfmtWrapped = pkgs.harasPackages.makeBubblewrapWrapper {
          name = "nixfmt";
          package = pkgs.nixfmt;
        };

        prettierWrapped = pkgs.harasPackages.makeBubblewrapWrapper {
          name = "prettier";
          package = pkgs.prettier;
        };

        taploWrapped = pkgs.harasPackages.makeBubblewrapWrapper {
          name = "taplo";
          package = pkgs.taplo;
        };

        cspellWrapped = pkgs.harasPackages.makeBubblewrapWrapper {
          name = "cspell";
          package = pkgs.cspell;
        };

        hxWrapped = pkgs.harasPackages.makeBubblewrapWrapper {
          name = "hx";
          package = pkgs.helix;
          # NOTE: an editor stops when it reads the terminal from another process
          # group
          nixpakModule.bubblewrap.sharePgid = true;
          files = {
            "~/.cache/helix" = {
              mode = "rw";
            };
            ".helix/languages.toml" = {
              mode = "ro";
              source = helixLanguagesToml;
            };
          };
        };

        testRunner = pkgs.harasPackages.writeNushellApplication {
          name = "dev-test";
          runtimeInputs = [
            pkgs.nix
            pkgs.git
          ];
          text = builtins.readFile ./test.nu;
        };

        profileRunner = pkgs.harasPackages.writeNushellApplication {
          name = "dev-profile";
          runtimeInputs = [ pkgs.nix ];
          text = builtins.readFile ./profile.nu;
        };

        # NOTE: the preview reads the files of the parts from the working tree,
        # so it gets their paths from the root of the repository and not the
        # ones of the store, and a change of a part shows without a reload
        relativeToRoot =
          path:
          let
            root = "${builtins.toString self}/";
            absolute = builtins.toString path;
          in
          if path == null then
            null
          else if lib.hasPrefix root absolute then
            lib.removePrefix root absolute
          else
            builtins.throw "The file ${absolute} of a part of the CLI is not in the repository.";

        cliParts = json.generate "toh-cli-parts.json" (
          lib.mapAttrsToList (name: part: {
            inherit name;
            file = relativeToRoot part.textFile;
            outputDir = relativeToRoot (part.outputDir or null);
            preview = relativeToRoot (selfLib.programs.cli.previews.${name} or null);
            variables = part.textVariables or { };
          }) selfLib.programs.cli.parts
        );

        # NOTE: gum and glow, because the preview runs the pickers and shows the
        # outputs of the CLI for real
        previewRunner = pkgs.harasPackages.writeNushellApplication {
          name = "dev-preview";
          runtimeInputs = [
            pkgs.git
            pkgs.harasPackages.flake-root
            pkgs.nushell
            pkgs.mustache-go
            pkgs.gum
            pkgs.glow
          ];
          text = builtins.readFile ./preview.nu;
        };

        external = [
          pkgs.nil
          pkgs.nix

          pkgs.ruff
          pkgs.fd
          pkgs.mdbook
          pkgs.delta
          pkgs.nix-diff
          pkgs.cachix

          pkgs.yaml-language-server
          pkgs.vscode-langservers-extracted
          pkgs.markdownlint-cli
          pkgs.marksman
          pkgs.treefmt
          pkgs.ast-grep
        ];
      in
      {
        packages = [
          nixfmtWrapped
          prettierWrapped
          taploWrapped
          cspellWrapped
          hxWrapped
        ]
        ++ external;

        nushell = {
          enable = true;
          libraries = [
            "src/nu"
            "src/nix/programs/cli/library"
          ];
        };

        git = {
          enable = true;
          ignore = {
            templates = [ "Nix" ];
            patterns = ''
              # Repository

              .env
              docs/book
              **/.nixos-test-history
            '';
          };
          attributes = ''
            * text=auto eol=lf
          '';
        };

        direnv = {
          enable = true;
          extra = "dotenv_if_exists .env";
        };

        editorconfig = {
          enable = true;
          settings."*" = {
            end_of_line = "lf";
            charset = "utf-8";
            max_line_length = 80;
            indent_style = "space";
            indent_size = 2;
            tab_width = 2;
            insert_final_newline = true;
            trim_trailing_whitespace = true;
          };
        };

        languages = {
          servers = {
            nil.command = "nil";

            taplo = {
              command = "taplo";
              arguments = [
                "lsp"
                "stdio"
              ];
            };

            yaml-language-server = {
              command = "yaml-language-server";
              arguments = [ "--stdio" ];
            };

            marksman = {
              command = "marksman";
              arguments = [ "server" ];
            };

            nu-lsp = {
              command = "nu";
              arguments = [ "--lsp" ];
            };

            ruff = {
              command = "ruff";
              arguments = [ "server" ];
            };

            vscode-json-language-server = {
              command = "vscode-json-language-server";
              arguments = [ "--stdio" ];
              config = {
                provideFormatter = true;
                format.enable = true;
                json.validate.enable = true;
              };
            };
          };

          languages = {
            nix = {
              servers = [ "nil" ];
              formatter = {
                command = lib.getExe pkgs.nixfmt;
                arguments = [
                  "--filename"
                  "%{buffer_name}"
                ];
              };
            };

            toml.servers = [ "taplo" ];

            yaml = {
              servers = [ "yaml-language-server" ];
              formatter = {
                command = lib.getExe pkgs.prettier;
                arguments = [
                  "--config"
                  (builtins.toString prettierConfig)
                  "--parser"
                  "yaml"
                ];
              };
            };

            json = {
              servers = [ "vscode-json-language-server" ];
              formatter = {
                command = lib.getExe pkgs.prettier;
                arguments = [
                  "--config"
                  (builtins.toString prettierConfig)
                  "--parser"
                  "json"
                ];
              };
            };

            markdown = {
              servers = [ "marksman" ];
              formatter = {
                command = lib.getExe pkgs.prettier;
                arguments = [
                  "--config"
                  (builtins.toString prettierConfig)
                  "--parser"
                  "markdown"
                ];
              };
            };

            nu.servers = [ "nu-lsp" ];

            python = {
              servers = [ "ruff" ];
              formatter = {
                command = lib.getExe pkgs.ruff;
                arguments = [
                  "format"
                  "-"
                ]
                ++ ruffSettings;
              };
            };
          };
        };

        license = {
          enable = true;
          spdx = "MIT";
          path = "LICENSE.md";
          attrs = {
            "<year>" = "2026";
            "<copyright holders>" = "haras-unicorn";
          };
        };

        codeOfConduct.contributorCovenant = {
          enable = true;
          path = "CODE_OF_CONDUCT.md";
        };

        cli.commands = {
          test = {
            description = "Run the NixOS tests (--jobs, --filter, --tier, --all, --tail, --prefetch, --compare).";
            packages = [ testRunner ];
            commands = ''dev-test "$@"'';
          };

          profile = {
            description = "Measure how long the NixOS tests take to evaluate (a regex of their names).";
            packages = [ profileRunner ];
            commands = ''dev-profile "$@"'';
          };

          preview = {
            description = "Run the CLI of the repository against a fake cluster (--scenario, --check).";
            packages = [ previewRunner ];
            commands = ''dev-preview --parts ${cliParts} "$@"'';
          };
        };

        workflows = {
          check = {
            on.pull_request = { };

            installable = null;

            steps = [
              { run = "nix develop --command dev check"; }
              { run = "nix flake check"; }
              # NOTE: not a flake check, because evaluating all the tests in
              # one process takes tens of GB; the faults and the VM tests run
              # before a release
              { run = "nix develop --command dev test --tier 1"; }
            ];
          };

          release-pr = {
            on.push.branches = [ "main" ];

            permissions = {
              contents = "write";
              "pull-requests" = "write";
            };

            installable = null;
            installNix = false;
            cachix = null;

            steps = [
              {
                uses = "googleapis/release-please-action@v4";
                "with" = {
                  command = "manifest";
                  token = "\${{ secrets.RELEASE_PLEASE_TOKEN }}";
                  "config-file" = ".release-please-config.json";
                  "manifest-file" = ".release-please-manifest.json";
                  "default-branch" = "main";
                };
              }
            ];
          };

          update = {
            on = {
              schedule = [ { cron = "0 6 * * 1"; } ];
              workflow_dispatch = { };
            };

            permissions = {
              contents = "write";
              "pull-requests" = "write";
            };

            installable = null;

            steps = [
              { run = "nix flake update"; }
              {
                uses = "peter-evans/create-pull-request@v6";
                "with" = {
                  token = "\${{ secrets.UPDATE_TOKEN }}";
                  body = "Automated flake.lock update.";
                  branch = "ci/update-flake-lock";
                  "commit-message" = "chore: update flake.lock";
                  title = "chore: update flake.lock";
                };
              }
            ];
          };
        };

        check.checks = {
          nu = {
            packages = [ pkgs.nushell ];
            # NOTE: the build of the check has none of the shell, so every
            # library is given by its path from the root, and Nushell finds a
            # library only by an absolute path
            commands = ''
              nu --include-path="$PWD/src/nu" src/nu/toh/test.nu
              nu --include-path="$PWD/src/nix/programs/cli/library" \
                src/nix/programs/cli/library/toh-cli/test.nu
            '';
          };

          preview = {
            packages = [
              pkgs.harasPackages.flake-root
              pkgs.nushell
            ];
            commands = ''
              nu src/nix/dev/preview.nu --check --root "$PWD" --parts ${cliParts}
            '';
          };

          interrupts = {
            packages = [ pkgs.nushell ];
            commands = ''
              nu src/nix/dev/interrupts.nu --root "$PWD"
            '';
          };

          cspell = {
            packages = [ cspellWrapped ];
            commands = "cspell lint . --no-progress";
          };

          ruff = {
            packages = [ pkgs.ruff ];
            commands = "ruff check ${lib.escapeShellArgs ruffSettings} .";
          };

          markdownlint = {
            packages = [ pkgs.markdownlint-cli ];
            commands = ''
              markdownlint --config ${markdownlintConfig} \
                --ignore-path .gitignore \
                --ignore CHANGELOG.md \
                --ignore LICENSE.md \
                .
            '';
          };

          deadnix = {
            packages = [
              pkgs.fd
              pkgs.deadnix
            ];
            commands = "fd --glob '*.nix' . -0 | xargs -0 -r deadnix --fail";
          };

          nil = {
            packages = [
              pkgs.fd
              pkgs.nil
            ];
            commands = ''
              status=0
              output="$(fd --glob '*.nix' . -0 | xargs -0 -r nil diagnostics 2>&1)" || status=$?
              if [ -n "$output" ]; then
                printf '%s\n' "$output" >&2
                status=1
              fi
              test "$status" -eq 0
            '';
          };
        };

        format.formatters = {
          nixfmt = {
            packages = [ nixfmtWrapped ];
            command = "nixfmt";
            includes = [ "*.nix" ];
          };

          ruff = {
            packages = [ pkgs.ruff ];
            command = "ruff";
            options = [ "format" ] ++ ruffSettings;
            includes = [ "*.py" ];
          };

          taplo = {
            packages = [ taploWrapped ];
            command = "taplo";
            options = [ "format" ];
            includes = [ "*.toml" ];
          };

          prettier = {
            packages = [ prettierWrapped ];
            command = "prettier";
            options = [
              "--write"
              "--config"
              (builtins.toString prettierConfig)
            ];
            includes = [
              "*.json"
              "*.md"
              "*.yaml"
              "*.yml"
            ];
            excludes = [
              "flake.lock"
              ".release-please-manifest.json"
              "CHANGELOG.md"
              "LICENSE.md"
            ];
          };
        };
      };
  };
}
