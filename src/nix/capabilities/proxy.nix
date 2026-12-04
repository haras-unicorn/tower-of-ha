{ lib, selfLib, ... }:

{
  self.nixosModules.capabilities-proxy = {
    flake = true;
    value =
      { lib, ... }:
      {
        options.toh.capabilities.proxy = {
          implementation = lib.mkOption {
            type = lib.types.nullOr (selfLib.implementing.type "proxy");
            default = null;
            description = ''
              The implementation of the proxy capability, the same on every machine of
              the cluster, or null for a cluster without it.
            '';
          };

          enable = lib.mkEnableOption ''
            a proxy on this machine that serves every address in
            `toh.meta.proxies`
          '';

          health = {
            port = lib.mkOption {
              type = lib.types.port;
              default = 9902;
              description = ''
                Port at the address of a proxy machine that answers over HTTP
                while the proxy serves, so DNS only names proxies that are up.
              '';
            };

            path = lib.mkOption {
              type = lib.types.str;
              default = "/ready";
              description = "Path of the health answer of a proxy.";
            };
          };

          ports = {
            https = lib.mkOption {
              type = lib.types.port;
              default = 443;
              description = ''
                Proxy port of every HTTP and HTTPS service. The proxy tells them
                apart by host name.
              '';
            };

            submit = lib.mkOption {
              type = lib.types.port;
              default = 25;
              description = "Proxy port of mail submission.";
            };

            tcpOffset = lib.mkOption {
              type = lib.types.port;
              default = 10000;
              description = ''
                Added to the port of a TCP service to give its port on the proxy.
              '';
            };
          };
        };
      };
  };

  /**
    The config that gives every service of the cluster its address on the
    proxies, which every implementation of the proxy capability serves: the
    relays, the machines that run a proxy, and the `toh.meta.proxies` of the
    services, with a check that every route leads to a service that has one.
    It takes the config of a machine, and an implementation sets it when it
    provides the capability.
  */
  self.lib.capabilities.proxy.addresses =
    config:
    let
      cfg = config.toh.capabilities.proxy;

      proxyMachines = builtins.filter (
        machine: machine.config.toh.capabilities.proxy.enable
      ) config.toh.meta.cluster.machineList;

      serviceNamesToMachineServices = lib.zipAttrs (
        builtins.map (machine: machine.meta.backends) config.toh.meta.cluster.machineList
      );

      # NOTE: a service with a route has no address of its own, it answers
      # on the address of the service it routes to
      proxiedServices = lib.filterAttrs (
        _: services: selfLib.endpoints.routeOf (builtins.head services) == null
      ) serviceNamesToMachineServices;

      makeProxy =
        serviceName: services:
        let
          endpointAttrs = selfLib.endpoints.endpoint.toAttrs (builtins.head services).endpoint;
          isHttpBased = builtins.elem endpointAttrs.protocol [
            "http"
            "https"
          ];
          isSubmit = endpointAttrs.protocol == "submit";
          protocol =
            if isSubmit then
              "submit"
            else if isHttpBased then
              "https"
            else
              endpointAttrs.layer7Protocol;
        in
        {
          endpoint.${protocol} = {
            host =
              if isSubmit then
                config.toh.capabilities.email.domain
              else
                "${serviceName}.${config.toh.meta.domains.service}";
            port =
              if isSubmit then
                cfg.ports.submit
              else if isHttpBased then
                cfg.ports.https
              else
                endpointAttrs.port + cfg.ports.tcpOffset;
          };
        };
    in
    {
      toh.meta.relays = builtins.map (machine: machine.meta.network.ip) proxyMachines;
      toh.meta.proxies = builtins.mapAttrs makeProxy proxiedServices;

      assertions = builtins.map (route: {
        assertion = builtins.hasAttr route.service proxiedServices;
        message = "The service '${route.name}' routes to '${route.service}', which has no proxy address.";
      }) (selfLib.endpoints.routes serviceNamesToMachineServices);
    };

  self.unitTests.capabilities-proxy =
    let
      exampleConfig = {
        toh.meta.domains.service = "toh.test";
        toh.capabilities.email.domain = "mail.test";
        toh.capabilities.proxy.ports = {
          https = 443;
          submit = 25;
          tcpOffset = 10000;
        };
        toh.meta.cluster.machineList = [
          {
            meta.network.ip = "10.0.0.1";
            meta.backends = {
              web.endpoint.https = {
                host = "10.0.0.1";
                port = 8080;
              };
              db.endpoint.tcp = {
                host = "10.0.0.1";
                port = 5432;
                layer7Protocol = "postgresql";
              };
            };
            config.toh.capabilities.proxy.enable = true;
          }
        ];
      };

      addresses = selfLib.capabilities.proxy.addresses exampleConfig;
    in
    {
      test-relays-are-the-proxy-machines = {
        expr = addresses.toh.meta.relays;
        expected = [ "10.0.0.1" ];
      };

      test-http-service-gets-the-https-port = {
        expr = addresses.toh.meta.proxies.web;
        expected.endpoint.https = {
          host = "web.toh.test";
          port = 443;
        };
      };

      test-tcp-service-gets-its-port-shifted = {
        expr = addresses.toh.meta.proxies.db;
        expected.endpoint.postgresql = {
          host = "db.toh.test";
          port = 15432;
        };
      };
    };
}
