{ lib, selfLib, ... }:

let
  # NOTE: the NSA asks for post-quantum signatures now, but the software
  # that checks certificates is not there yet: Envoy, which connects to
  # nearly every service, cannot offer ML-DSA signatures as a client, so the
  # CA and the leaves are classical by default, and a leaf asks for
  # `postQuantum` when everything that connects to it can take it
  algorithms = {
    classical = "ec-p384";
    postQuantum = "ml-dsa-87";
  };

  /**
    The cryl step of a leaf certificate, signed by the CA of the cluster: name
    is the prefix of the names of its secrets, so its key is `<name>-private`
    and its certificate `<name>-public`. sans go into the certificate as they
    are, in their order. inCluster is for a leaf made among the steps of the
    run, where the secrets of the CA are in the same directory, and not in
    the one above, which is where a machine finds them. algorithm is the one
    of the key of the leaf, one of algorithms.
  */
  tlsLeaf =
    {
      name,
      commonName,
      sans,
      inCluster ? false,
      algorithm ? algorithms.classical,
    }:
    let
      ca = if inCluster then "" else "../";
    in
    {
      step = "tls-leaf";
      inherit algorithm;
      common_name = commonName;
      organization = "ToH";
      inherit sans;
      config = "${name}-cert-config";
      request_config = "${name}-cert-request-config";
      private = "${name}-private";
      request = "${name}-cert-request";
      ca_private = "${ca}openssl-ca-private";
      ca_public = "${ca}openssl-ca-public";
      serial = "${ca}openssl-ca-serial";
      public = "${name}-public";
    };

  /**
    The cryl step that writes the private key of a leaf, made by tlsLeaf under
    name, again as `<name>-private-seed`, with only the seed of an ML-DSA key
    in it. BoringSSL, which Envoy uses, refuses the key that OpenSSL writes by
    default, because it holds the expanded key too. A key of another algorithm
    comes out as it was.
  */
  seedOnlyKey = name: {
    step = "script";
    name = "${name}-private-seed-script";
    text = ''
      ^openssl pkey -in ${name}-private -provparam ml-dsa.output_formats=seed-only -out ${name}-private-seed
    '';
  };

  /**
    The sops secrets of a leaf certificate that tlsLeaf made under name: its
    public and its private part, and, when ca is not null, the certificate of
    the CA under the name ca. attrs, like the owner and the group, go into
    each of them. paths can set where each of them goes, under the names ca,
    public and private. seedOnly is for software that needs the key that
    seedOnlyKey made, like Go and BoringSSL.
  */
  sopsSecrets =
    {
      name,
      ca ? null,
      attrs ? { },
      paths ? { },
      seedOnly ? false,
    }:
    let
      withPath =
        part: secret:
        attrs
        // secret
        // lib.optionalAttrs (paths ? ${part}) {
          path = paths.${part};
        };
    in
    {
      "${name}-public" = withPath "public" {
        mode = selfLib.sops.modes.public;
      };
      "${name}-private" = withPath "private" (
        {
          mode = selfLib.sops.modes.private;
        }
        // lib.optionalAttrs seedOnly {
          key = "${name}-private-seed";
        }
      );
    }
    // lib.optionalAttrs (ca != null) {
      ${ca} = withPath "ca" {
        key = "openssl-ca-public";
        mode = selfLib.sops.modes.public;
      };
    };
in
{
  self.lib.programs.pki = {
    inherit
      tlsLeaf
      sopsSecrets
      seedOnlyKey
      algorithms
      ;

    /**
      The key in cryl of the certificate of the CA of the cluster, which a
      client of a service behind the proxy, like the CLI, checks it with.
    */
    authority = "openssl-ca-public";
  };

  self.unitTests.pki = {
    test-tls-leaf-on-machine = {
      expr = tlsLeaf {
        name = "example";
        commonName = "toh";
        sans = [
          "example.local"
          "127.0.0.1"
        ];
      };
      expected = {
        step = "tls-leaf";
        algorithm = "ec-p384";
        common_name = "toh";
        organization = "ToH";
        sans = [
          "example.local"
          "127.0.0.1"
        ];
        config = "example-cert-config";
        request_config = "example-cert-request-config";
        private = "example-private";
        request = "example-cert-request";
        ca_private = "../openssl-ca-private";
        ca_public = "../openssl-ca-public";
        serial = "../openssl-ca-serial";
        public = "example-public";
      };
    };

    test-tls-leaf-in-cluster = {
      expr =
        builtins.removeAttrs
          (tlsLeaf {
            name = "example";
            commonName = "toh";
            sans = [ ];
            inCluster = true;
          })
          [
            "step"
            "algorithm"
          ];
      expected = {
        common_name = "toh";
        organization = "ToH";
        sans = [ ];
        config = "example-cert-config";
        request_config = "example-cert-request-config";
        private = "example-private";
        request = "example-cert-request";
        ca_private = "openssl-ca-private";
        ca_public = "openssl-ca-public";
        serial = "openssl-ca-serial";
        public = "example-public";
      };
    };

    test-seed-only-key = {
      expr = seedOnlyKey "example";
      expected = {
        step = "script";
        name = "example-private-seed-script";
        text = ''
          ^openssl pkey -in example-private -provparam ml-dsa.output_formats=seed-only -out example-private-seed
        '';
      };
    };

    test-sops-secrets-seed-only = {
      expr =
        (sopsSecrets {
          name = "example";
          seedOnly = true;
        })."example-private";
      expected = {
        mode = selfLib.sops.modes.private;
        key = "example-private-seed";
      };
    };

    test-sops-secrets = {
      expr = sopsSecrets {
        name = "example";
        ca = "example-ca";
        attrs.owner = "example";
      };
      expected = {
        example-public = {
          owner = "example";
          mode = selfLib.sops.modes.public;
        };
        example-private = {
          owner = "example";
          mode = selfLib.sops.modes.private;
        };
        example-ca = {
          owner = "example";
          key = "openssl-ca-public";
          mode = selfLib.sops.modes.public;
        };
      };
    };

    test-sops-secrets-paths = {
      expr = sopsSecrets {
        name = "example";
        paths.private = "/run/example.key";
      };
      expected = {
        example-public.mode = selfLib.sops.modes.public;
        example-private = {
          mode = selfLib.sops.modes.private;
          path = "/run/example.key";
        };
      };
    };

    test-sops-secrets-without-ca = {
      expr = builtins.attrNames (sopsSecrets {
        name = "example";
      });
      expected = [
        "example-private"
        "example-public"
      ];
    };
  };
}
