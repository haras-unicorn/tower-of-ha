{ selfLib, ... }:

# NOTE: every member of a vpn runs the implementation, so this contract has no
# separate client and the members check each other; network picks one of the
# layouts below

{
  self.lib.test.testModules.contracts-vpn =
    { lib, config, ... }:
    let
      cfg = config.toh.test.contracts.vpn;
    in
    {
      options.toh.test.contracts.vpn = selfLib.test.contract.options "vpn" // {
        network = lib.mkOption {
          type = lib.types.enum [
            "mesh"
            "relay"
          ];
          description = ''
            `mesh` puts every member on one network, `relay` puts two members
            in homes behind NAT routers and a third on the internet between
            them.
          '';
        };

        mode = lib.mkOption {
          type = lib.types.enum [
            "proxy"
            "punch"
          ];
          default = "proxy";
          description = ''
            For the relay network: `proxy` checks that the homes talk through
            the relay when they cannot reach each other, `punch` that they
            reach each other directly through their NATs once the relay
            introduced them.
          '';
        };

        stun = lib.mkOption {
          type = lib.types.bool;
          default = false;
          internal = true;
          description = ''
            Whether the implementation needs a STUN server to punch through
            NAT. The implementation turns it on and reads `stunServers`.
          '';
        };

        stunServers = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
          description = "Addresses of the STUN server, when the test runs one";
        };
      };

      config = lib.mkIf cfg.enable {
        toh.test.contracts.vpn.servers = lib.mkDefault 5;
      };
    };

  # NOTE: the mesh layout of the vpn contract: every node is on one vlan and
  # reaches every other node through the vpn
  self.lib.test.testModules.contracts-vpn-mesh =
    {
      lib,
      config,
      ...
    }:
    let
      cfg = config.toh.test.contracts.vpn;

      vlan = 1;
      vlanString = builtins.toString vlan;

      # NOTE: with virtualisation.vlans the test framework adds its own
      # address next to the one picked here, and udp replies then leave
      # from an address the peer did not dial
      vlanInterface = {
        inherit vlan;
        assignIP = false;
      };

      addressOffset = 10;
      addressPrefix = "192.168.${vlanString}";

      amount = cfg.servers;

      subnetConfig = config.toh.test.network.subnet;

      controllerNumber = amount;
      enableController = config: config.toh.test.clusters.number == controllerNumber;

      controllerAddressNumber = addressOffset + controllerNumber;
      controllerAddressNumberString = builtins.toString controllerAddressNumber;
      controllerAddress = "${addressPrefix}.${controllerAddressNumberString}";

      controllerZone = "test.toh";
      controllerDomain = "controller.${controllerZone}";
      controllerDomainSecret = "controller-domain";

      dnsAddress = addressPrefix + "." + builtins.toString (addressOffset + 32);
    in
    {
      config = lib.mkIf (cfg.enable && cfg.network == "mesh") (
        lib.mkMerge [
          (selfLib.test.ofKind config.toh.test.kind {
            dns = {
              virtualisation.interfaces.eth1 = vlanInterface;
              networking.interfaces.eth1.ipv4.addresses = [
                {
                  address = dnsAddress;
                  prefixLength = 24;
                }
              ];

              toh.meta.network.ip = dnsAddress;
              toh.meta.network.interface = "eth1";
            };
          })
          {
            toh.test.network.enable = false;

            toh.test.dns.enable = true;
            toh.test.dns.zones = {
              ${controllerZone} = {
                ${controllerDomain} = controllerAddress;
              };
            };

            toh.test.cryl.cluster = [
              {
                mesh = {
                  generations = [
                    {
                      generator = "text";
                      arguments = {
                        name = controllerDomainSecret;
                        text = controllerDomain;
                      };
                    }
                  ];
                };
              }
            ];

            toh.test.clusters.node.amount = amount;
            toh.test.clusters.node.module =
              { lib, config, ... }:
              let
                addressNumber = addressOffset + config.toh.test.clusters.number;
                addressNumberString = builtins.toString addressNumber;
                address = "192.168.${vlanString}.${addressNumberString}";

                meshAddressNumber = config.toh.test.clusters.number;
                meshAddressNumberString = builtins.toString meshAddressNumber;
                meshAddress = "${subnetConfig.prefix}.${meshAddressNumberString}";
              in
              {
                imports = [ cfg.server ];

                virtualisation.interfaces.eth1 = vlanInterface;
                networking.interfaces.eth1.ipv4.addresses = [
                  {
                    inherit address;
                    prefixLength = 24;
                  }
                ];
                networking.nameservers = lib.mkForce [ dnsAddress ];

                toh.meta.network.ip = meshAddress;
                toh.meta.network.interface = "toh";
                toh.meta.domains.machineSecret = lib.mkIf (enableController config) controllerDomainSecret;
              };

            toh.test.commands.enable = true;
            toh.test.commands.perNodeInCluster.node = [
              ''command_node.wait_for_unit("network-online.target", timeout=WAIT_UNIT)''
              ''command_node.wait_until_succeeds("ip link show toh", timeout=WAIT_UNIT)''
              (node: ''
                command_node.wait_until_succeeds(
                  "ip addr show toh | grep -q '${node.toh.meta.network.ip}'",
                  timeout=WAIT_UNIT,
                )
              '')
              (
                { machineList, ... }:
                builtins.map (other: ''
                  command_node.wait_until_succeeds("ping -c 3 ${other.toh.meta.network.ip}", timeout=WAIT_SETTLE)
                '') machineList
              )
            ];
          }
        ]
      );
    };

  # NOTE: the relay layout of the vpn contract: two homes behind NAT routers and
  # a relay on the "internet" between them, the way people run a VPN from home:
  #
  #   node1 (vlan 1) - router1 \
  #                              vlan 3: relay, dns
  #   node2 (vlan 2) - router2 /
  #
  # In the proxy mode the routers drop traffic to each other, so the nodes can
  # only talk through the relay. In the punch mode they can, so the nodes find
  # each other through the relay and then punch through both NATs directly; the
  # test waits until node1's pings to node2 leave towards router2 and then cuts
  # the relay off.
  self.lib.test.testModules.contracts-vpn-relay =
    {
      config,
      lib,
      ...
    }:
    let
      cfg = config.toh.test.contracts.vpn;

      subnetConfig = config.toh.test.network.subnet;

      controllerZone = "test.toh";
      controllerDomain = "controller.${controllerZone}";
      controllerDomainSecret = "controller-domain";

      internet = {
        relay = "192.168.3.10";
        dns = "192.168.3.30";
        router1 = "192.168.3.1";
        router2 = "192.168.3.2";
      };

      homes = {
        "1" = {
          router = "192.168.1.1";
          node = "192.168.1.20";
          otherRouter = internet.router2;
        };
        "2" = {
          router = "192.168.2.1";
          node = "192.168.2.20";
          otherRouter = internet.router1;
        };
      };

      stun = {
        listening-port = 3478;
        alt-listening-port = 3479;
      };

      useStun = cfg.stun && cfg.mode == "punch";

      stunServers = [
        "${internet.dns}:${builtins.toString stun.listening-port}"
        "${internet.dns}:${builtins.toString stun.alt-listening-port}"
      ];

      # NOTE: with virtualisation.vlans the test framework adds its own
      # address next to the one picked here, and udp replies then leave
      # from an address the peer did not dial
      vlanInterface = vlan: {
        inherit vlan;
        assignIP = false;
      };

      address = ip: [
        {
          address = ip;
          prefixLength = 24;
        }
      ];

      router =
        home:
        let
          homeConfig = homes.${home};
        in
        {
          virtualisation.interfaces.eth1 = vlanInterface (lib.toInt home);
          virtualisation.interfaces.eth2 = vlanInterface 3;
          networking.interfaces.eth1.ipv4.addresses = address homeConfig.router;
          networking.interfaces.eth2.ipv4.addresses = address internet."router${home}";

          networking.nat = {
            enable = true;
            internalInterfaces = [ "eth1" ];
            externalInterface = "eth2";
          };

          networking.firewall.extraCommands = lib.mkIf (cfg.mode == "proxy") ''
            iptables -I FORWARD 1 -d ${homeConfig.otherRouter} -j DROP
            iptables -I FORWARD 1 -s ${homeConfig.otherRouter} -j DROP
          '';
        };

      node =
        home:
        let
          homeConfig = homes.${home};
        in
        {
          imports = [ cfg.server ];

          virtualisation.interfaces.eth1 = vlanInterface (lib.toInt home);
          networking.interfaces.eth1.ipv4.addresses = address homeConfig.node;
          networking.defaultGateway = {
            address = homeConfig.router;
            interface = "eth1";
          };
          networking.nameservers = lib.mkForce [ internet.dns ];

          toh.meta.network.ip = "${subnetConfig.prefix}.1${home}";
          toh.meta.network.interface = "toh";
        };
    in
    {
      config = lib.mkIf (cfg.enable && cfg.network == "relay") (
        lib.mkMerge [
          {
            toh.test.contracts.vpn.stunServers = lib.mkIf useStun stunServers;

            toh.test.network.enable = false;

            toh.test.dns.enable = true;
            toh.test.dns.zones = {
              ${controllerZone} = {
                ${controllerDomain} = [ internet.relay ];
              };
            };

            toh.test.cryl.cluster = [
              {
                relay = {
                  generations = [
                    {
                      generator = "text";
                      arguments = {
                        name = controllerDomainSecret;
                        text = controllerDomain;
                      };
                    }
                  ];
                };
              }
            ];

          }
          (selfLib.test.ofKind config.toh.test.kind {
            dns = {
              virtualisation.interfaces.eth1 = vlanInterface 3;
              networking.interfaces.eth1.ipv4.addresses = address internet.dns;

              services.coturn = lib.mkIf useStun {
                enable = true;
                listening-ips = [ internet.dns ];
                inherit (stun) listening-port alt-listening-port;
                no-cli = true;
                no-tls = true;
                no-dtls = true;
                # NOTE: easytier asks for stun over udp only
                extraConfig = ''
                  stun-only
                  no-tcp
                '';
              };
              networking.firewall.allowedUDPPorts = lib.mkIf useStun [
                stun.listening-port
                stun.alt-listening-port
              ];
            };

            relay = {
              imports = [ cfg.server ];

              virtualisation.interfaces.eth1 = vlanInterface 3;
              networking.interfaces.eth1.ipv4.addresses = address internet.relay;
              networking.nameservers = lib.mkForce [ internet.dns ];

              toh.meta.network.ip = "${subnetConfig.prefix}.1";
              toh.meta.network.interface = "toh";
              toh.meta.domains.machineSecret = controllerDomainSecret;
            };

            router1 = router "1";
            router2 = router "2";

            node1 = node "1";
            node2 = node "2";
          })
          {
            toh.test.commands.suffix = ''
              relay.wait_for_unit("network-online.target", timeout=WAIT_UNIT)
              node1.wait_for_unit("network-online.target", timeout=WAIT_UNIT)
              node2.wait_for_unit("network-online.target", timeout=WAIT_UNIT)

              relay.wait_until_succeeds("ip link show toh", timeout=WAIT_UNIT)
              node1.wait_until_succeeds("ip link show toh", timeout=WAIT_UNIT)
              node2.wait_until_succeeds("ip link show toh", timeout=WAIT_UNIT)

              relay.wait_until_succeeds("ip addr show toh | grep -q '${subnetConfig.prefix}.1'", timeout=WAIT_UNIT)
              node1.wait_until_succeeds("ip addr show toh | grep -q '${subnetConfig.prefix}.11'", timeout=WAIT_UNIT)
              node2.wait_until_succeeds("ip addr show toh | grep -q '${subnetConfig.prefix}.12'", timeout=WAIT_UNIT)

              node1.succeed("ping -c 3 ${internet.relay}")
              node2.succeed("ping -c 3 ${internet.relay}")
              relay.fail("ping -c 1 ${homes."1".node}")
              relay.fail("ping -c 1 ${homes."2".node}")
              node1.fail("ping -c 1 ${homes."2".node}")
              node2.fail("ping -c 1 ${homes."1".node}")

              node1.wait_until_succeeds("ping -c 1 ${subnetConfig.prefix}.1", timeout=WAIT_SETTLE)
              node2.wait_until_succeeds("ping -c 1 ${subnetConfig.prefix}.1", timeout=WAIT_SETTLE)
              relay.succeed("ping -c 3 ${subnetConfig.prefix}.11")
              relay.succeed("ping -c 3 ${subnetConfig.prefix}.12")

              node1.wait_until_succeeds("ping -c 1 ${subnetConfig.prefix}.12", timeout=WAIT_SETTLE)
              node2.wait_until_succeeds("ping -c 1 ${subnetConfig.prefix}.11", timeout=WAIT_SETTLE)
              node1.succeed("ping -c 3 ${subnetConfig.prefix}.12")
              node2.succeed("ping -c 3 ${subnetConfig.prefix}.11")
            ''
            + lib.optionalString (cfg.mode == "punch") ''

              node1.succeed("iptables -I OUTPUT 1 -d ${internet.router2} -p udp -m comment --comment toh-direct")
              node1.wait_until_succeeds("""
                count() { iptables -vnxL OUTPUT | awk '/toh-direct/ {print $1}'; }
                before=$(count)
                ping -c 5 -i 0.2 ${subnetConfig.prefix}.12 >/dev/null
                [ $(( $(count) - before )) -ge 5 ]
              """, timeout=WAIT_SETTLE)

              relay.succeed("iptables -I INPUT 1 -p udp -j DROP")
              relay.succeed("iptables -I OUTPUT 1 -p udp -j DROP")
              node1.succeed("ping -c 3 ${subnetConfig.prefix}.12")
              node2.succeed("ping -c 3 ${subnetConfig.prefix}.11")
            '';
          }
        ]
      );
    };
}
