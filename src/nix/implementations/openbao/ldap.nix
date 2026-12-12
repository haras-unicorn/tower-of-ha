{ selfLib, ... }:

{
  self.nixosModules.services-openbao-ldap = {
    flake = true;
    value =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        cfg = config.toh.services.openbao;

        ldap = config.toh.capabilities.ldap;

        # NOTE: OpenBao 2.7 has the LDAP login only as a plugin of
        # openbao-plugins, which nixpkgs does not package yet; it is built like
        # the plugins nixpkgs has, from the same commit as its secrets-ldap
        authLdap = pkgs.openbaoPlugins.callPackage (
          { fetchFromGitHub, mkOpenbaoPlugin }:
          mkOpenbaoPlugin (finalAttrs: {
            plugin = "auth-ldap";
            pluginType = "auth";
            pluginName = "ldap";
            version = "0.2.0";

            src = fetchFromGitHub {
              owner = "openbao";
              repo = "openbao-plugins";
              tag = "auth-ldap-v${finalAttrs.version}";
              hash = "sha256-LlwGH3C4eG3dkTb0yWaD6scmJ9OprCULvTmvU7CMvkQ=";
            };

            vendorHash = "sha256-fY20ZgdqLkA+myIDTHKvaBzTqfu2jwu4+FJR0/yNtKU=";

            meta.description = "OpenBao auth plugin to log in with an account of LDAP";
          })
        ) { };

        user = selfLib.services.openbao.user;
        group = selfLib.services.openbao.group;
      in
      {
        options.toh.services = {
          openbao = {
            ldap = {
              enable = lib.mkEnableOption "logging in to OpenBao with an account of LDAP" // {
                default = cfg.init.enable && selfLib.implementing.provided config "ldap";
                defaultText = lib.literalExpression "true when OpenBao runs here and the cluster has LDAP";
              };

              group = lib.mkOption {
                type = lib.types.str;
                default = ldap.adminGroup;
                defaultText = lib.literalExpression "config.toh.capabilities.ldap.adminGroup";
                description = ''
                  The group of LDAP whose members get the admin policy of
                  OpenBao when they log in. The admins of the directory decide
                  who is in any group, so another group would trust them all
                  the same.
                '';
              };

              tokenTtl = lib.mkOption {
                type = lib.types.str;
                default = "1h";
                description = "How long a token of a login lasts before it has to be renewed.";
              };

              tokenMaxTtl = lib.mkOption {
                type = lib.types.str;
                default = "8h";
                description = "How long a token of a login lasts at most, renewed or not.";
              };
            };
          };
        };

        config = lib.mkIf cfg.ldap.enable {
          services.openbao.plugins = [ authLdap ];

          # NOTE: the user OpenBao binds as to look people up, which may only
          # read the directory
          toh.capabilities.ldap.apps.openbao = {
            inherit user group;
            permissions = [ selfLib.capabilities.ldap.permissions.readOnly ];
          };

          # NOTE: OpenBao checks the certificate of the directory against the
          # CA of the cluster, which it gets from here
          toh.programs.pki.installCa = true;
        };
      };
  };
}
