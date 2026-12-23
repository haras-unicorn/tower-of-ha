{ selfLib, lib, ... }:

{
  self.lib.programs.cli.parts.dns = {
    textFile = ./cli.nu;
    outputDir = ./.;
  };

  self.lib.programs.cli.previews.dns = ./preview.toml;

  self.lib.capabilities.dns.routeToIp =
    domains: ip:
    builtins.mapAttrs
      (
        _: domains:
        builtins.listToAttrs (
          builtins.map (domain: {
            name = domain;
            value = ip;
          }) domains
        )
      )
      (
        builtins.groupBy (
          domain:
          builtins.concatStringsSep "." (
            lib.reverseList (lib.take 2 (lib.reverseList (lib.splitString "." domain)))
          )
        ) domains
      );

  self.nixosModules.capabilities-dns = {
    flake = true;
    value =
      {
        lib,
        config,
        pkgs,
        ...
      }:
      {
        config = lib.mkIf (selfLib.implementing.provided config "dns") {
          toh.programs.cli.parts.dns = lib.mkMerge [
            selfLib.programs.cli.parts.dns
            {
              runtimeInputs = [ pkgs.dig ];
              textVariables = {
                TOH_CLI_DNS = builtins.toJSON {
                  servers = selfLib.cluster.capabilityAddresses config "dns";
                  inherit (config.toh.programs.cli) timeout;
                };
              };
            }
          ];
        };

        options.toh.capabilities.dns = {
          enable = lib.mkEnableOption "serving the dns capability from this machine";

          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "dns");
            default = null;
            description = ''
              The implementation of the dns capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };

        };
      };
  };
  self.unitTests.dns =
    let
      routeToIp = selfLib.capabilities.dns.routeToIp;
    in
    {
      test-empty-domains = {
        expr = routeToIp [ ] "192.168.1.1";
        expected = { };
      };

      test-single-domain = {
        expr = routeToIp [ "example.com" ] "192.168.1.1";
        expected = {
          "example.com" = {
            "example.com" = "192.168.1.1";
          };
        };
      };

      test-multiple-domains-same-zone = {
        expr = routeToIp [ "a.example.com" "b.example.com" ] "10.0.0.1";
        expected = {
          "example.com" = {
            "a.example.com" = "10.0.0.1";
            "b.example.com" = "10.0.0.1";
          };
        };
      };

      test-mixed-tld-zones = {
        expr = routeToIp [ "test.co.uk" "test.org" ] "172.16.0.1";
        expected = {
          "co.uk" = {
            "test.co.uk" = "172.16.0.1";
          };
          "test.org" = {
            "test.org" = "172.16.0.1";
          };
        };
      };

      test-three-part-tld = {
        expr = routeToIp [ "sub.test.co.uk" ] "192.168.0.5";
        expected = {
          "co.uk" = {
            "sub.test.co.uk" = "192.168.0.5";
          };
        };
      };

      test-ipv6 = {
        expr = routeToIp [ "example.net" ] "2001:db8::1";
        expected = {
          "example.net" = {
            "example.net" = "2001:db8::1";
          };
        };
      };
    };

}
