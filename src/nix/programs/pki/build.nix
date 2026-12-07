{ selfLib, ... }:

{
  self.nixosModules.pki-build-on-activation = {
    flake = true;
    value =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        cfg = config.security.pki;

        cacertPackage = pkgs.cacert.override {
          blacklist = cfg.caCertificateBlacklist;
          extraCertificateFiles = cfg.certificateFiles;
          extraCertificateStrings = cfg.certificates;
        };

        buildCaBundleAndP11KitTrust = selfLib.nushell.makeApplication pkgs {
          name = "build-ca-bundle-and-p11-kit-trust";
          runtimeInputs = [
            pkgs.buildcatrust
            pkgs.coreutils
          ];
          textFile = ./script.nu;
          textVariables = {
            TOH_PKI_CERTDATA = "${pkgs.cacert.src}";
            TOH_PKI_CERTIFICATES = builtins.toJSON cfg.certificates;
            TOH_PKI_CERTIFICATE_FILES = builtins.toJSON (
              builtins.map (file: "${file}") (cfg.certificateFiles ++ cfg.certificatePaths)
            );
            TOH_PKI_BLOCKLIST = builtins.toJSON cfg.caCertificateBlacklist;
            TOH_PKI_BUNDLE_OUTPUT =
              if cfg.useCompatibleBundle then "ca-no-trust-rules-bundle.crt" else "ca-bundle.crt";
            TOH_PKI_BUNDLE_PATH = "${cfg.caBundlePackage}";
            TOH_PKI_P11KIT_PATH = "${cfg.caP11KitTrustPackage}";
          };
        };
      in
      {
        options = {
          security.pki = {
            caP11KitTrustPackage = lib.mkOption {
              type = lib.types.path;
              internal = true;
            };

            caP11KitTrust = lib.mkOption {
              type = lib.types.path;
              readOnly = true;
              description = ''
                (Read-only) the path to the final p11-kit trust of certificate authorities as a single file.
              '';
            };

            certificatePaths = lib.mkOption {
              type = lib.types.listOf lib.types.path;
              default = [ ];
              example = lib.literalExpression ''[ "/persist/certs/myca.crt" ]'';
              description = ''
                Extra CA cert files added during activation (merged with certificateFiles).
                Use for runtime-managed certs.
              '';
            };

            buildOnActivation = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Build CA bundle during activation using merged certs.
                Overrides security.pki.installCACerts.
              '';
            };

            buildWithService = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Build CA bundle with systemd service using merged certs.
                Overrides security.pki.installCACerts.
              '';
            };

            buildPackage = lib.mkOption {
              type = lib.types.package;
              default = pkgs.buildCaBundleAndP11KitTrust;
              description = ''
                Package with which to build CA bundle and p11-kit trust on activation or with service.
              '';
            };
          };
        };

        config = lib.mkMerge [
          {
            security.pki.caP11KitTrustPackage = "${cacertPackage.p11kit}/etc/ssl/trust-source/ca-bundle.trust.p11-kit";
            security.pki.caP11KitTrust = cfg.caP11KitTrustPackage;
            nixpkgs.overlays = [
              (_: _: {
                inherit buildCaBundleAndP11KitTrust;
              })
            ];
          }
          (lib.mkIf cfg.installCACerts {
            environment.etc."ssl/trust-source".enable = false;
            environment.etc."ssl/trust-source/ca-bundle.trust.p11-kit".source = cfg.caP11KitTrust;
          })
          (lib.mkIf (cfg.buildOnActivation || cfg.buildWithService) {
            security.pki.caBundlePackage = lib.mkOverride (
              lib.modules.defaultOverridePriority - 1
            ) "/etc/ssl/certs/ca-certificates.crt";
            security.pki.caP11KitTrustPackage = lib.mkOverride (
              lib.modules.defaultOverridePriority - 1
            ) "/etc/ssl/trust-source/ca-bundle.trust.p11-kit";

            security.pki.installCACerts = false;
            environment.etc."ssl/certs/ca-bundle.crt".source = cfg.caBundle;
            environment.etc."pki/tls/certs/ca-bundle.crt".source = cfg.caBundle;
          })
          (lib.mkIf cfg.buildOnActivation {
            system.activationScripts.build-ca-bundle-and-p11-kit-trust = {
              text = lib.getExe cfg.buildPackage;
            };
          })
          (lib.mkIf cfg.buildWithService {
            systemd.services.build-ca-bundle-and-p11-kit-trust = {
              wantedBy = [ "sysinit.target" ];
              after = [ "local-fs.target" ];
              requiredBy = [ "sysinit-reactivation.target" ];
              before = [ "sysinit-reactivation.target" ];
              serviceConfig = {
                Type = "oneshot";
                ExecStart = lib.getExe cfg.buildPackage;
                RemainAfterExit = true;
              };
              unitConfig.DefaultDependencies = "no";
              unitConfig.RequiresMountsFor = cfg.certificatePaths;
            };
          })
        ];
      };
  };
}
