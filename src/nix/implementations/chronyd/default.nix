{ selfLib, ... }:

{
  self.nixosModules.services-chronyd = {
    flake = true;
    value =
      { lib, config, ... }:
      let
        cfg = config.toh.services.chronyd;

        subnet = config.toh.meta.network.subnet;

        ntpPort = 123;
      in
      {
        imports = [ (selfLib.implementing.follow "time" "chronyd") ];

        options.toh.services = {
          chronyd = {
            enable = lib.mkEnableOption ''
              serving time with Chrony to the network of the cluster, on top of
              the client of Chrony
            '';
          };
        };

        config = lib.mkIf cfg.enable {
          toh.services.chrony-client.enable = true;

          services.chrony.extraConfig = ''
            allow ${subnet.ip}/${builtins.toString subnet.bits}
          '';

          toh.meta.ports.udp.register.${builtins.toString ntpPort} = "chronyd";

          networking.firewall.allowedUDPPorts = [ ntpPort ];
        };
      };
  };
}
