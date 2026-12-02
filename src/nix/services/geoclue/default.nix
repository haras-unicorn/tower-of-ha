{
  self.nixosModules.services-geoclue = {
    flake = true;
    value =
      {
        config,
        lib,
        ...
      }:
      let
        cfg = config.toh.services.geoclue;

        locality = config.toh.meta.locality;
      in
      {
        options.toh.services = {
          geoclue = {
            enable = lib.mkEnableOption "Geoclue";

            staticGeolocationSecret = lib.mkOption {
              type = lib.types.str;
              default = "${locality.region}-${locality.dataCenter}-geoclue-static-geolocation";
              description = "Static geoclue geolocation configuration file";
            };
          };
        };

        config = lib.mkIf cfg.enable {
          # NOTE: geoclue finds no location without avahi, and the module of
          # nixpkgs does not turn it on, see
          # https://github.com/NixOS/nixpkgs/issues/329522
          services.avahi.enable = true;
          services.geoclue2.enable = true;
          services.geoclue2.enableStatic = true;
          # NOTE: the static location comes from a secret of the machine, in
          # place of the file that nixpkgs makes from its options
          environment.etc.geolocation.enable = lib.mkForce false;

          location.provider = "geoclue2";
          i18n.defaultLocale = "en_US.UTF-8";
          services.automatic-timezoned.enable = true;

          toh.meta.sops.secrets."geoclue-static-geolocation" = {
            path = "/etc/geolocation";
            owner = "geoclue";
            group = "geoclue";
            mode = "0440";
          };

          toh.meta.cryl.machine = [
            {
              geoclue = {
                generations = [
                  {
                    generator = "copy";
                    arguments = {
                      from = "external/${cfg.staticGeolocationSecret}";
                      to = "geoclue-static-geolocation";
                    };
                  }
                ];
              };
            }
          ];
        };
      };
  };
}
