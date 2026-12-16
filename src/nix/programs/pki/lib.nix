{ lib, ... }:

let
  /**
    The cryl generation of a leaf certificate, signed by the CA of the
    cluster: name is the prefix of the names of its secrets, so its key is
    `<name>-private` and its certificate `<name>-public`. sans go into the
    certificate as they are, in their order. inCluster is for a leaf made
    among the generations of the cluster, where the secrets of the CA have no
    `cluster/` in front of them.
  */
  tlsLeaf =
    {
      name,
      commonName,
      sans,
      inCluster ? false,
    }:
    let
      ca = if inCluster then "" else "cluster/";
    in
    {
      generator = "tls-leaf";
      arguments = {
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
        renew = true;
      };
    };

  /**
    The sops secrets of a leaf certificate that tlsLeaf made under name: its
    public and its private part, and, when ca is not null, the certificate of
    the CA under the name ca. attrs, like the owner and the group, go into
    each of them. paths can set where each of them goes, under the names ca,
    public and private.
  */
  sopsSecrets =
    {
      name,
      ca ? null,
      attrs ? { },
      paths ? { },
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
        public = true;
      };
      "${name}-private" = withPath "private" {
        mode = "0400";
      };
    }
    // lib.optionalAttrs (ca != null) {
      ${ca} = withPath "ca" {
        key = "openssl-ca-public";
        public = true;
      };
    };
in
{
  self.lib.programs.pki = {
    inherit tlsLeaf sopsSecrets;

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
        generator = "tls-leaf";
        arguments = {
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
          ca_private = "cluster/openssl-ca-private";
          ca_public = "cluster/openssl-ca-public";
          serial = "cluster/openssl-ca-serial";
          public = "example-public";
          renew = true;
        };
      };
    };

    test-tls-leaf-in-cluster = {
      expr =
        (tlsLeaf {
          name = "example";
          commonName = "toh";
          sans = [ ];
          inCluster = true;
        }).arguments;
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
        renew = true;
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
          public = true;
        };
        example-private = {
          owner = "example";
          mode = "0400";
        };
        example-ca = {
          owner = "example";
          key = "openssl-ca-public";
          public = true;
        };
      };
    };

    test-sops-secrets-paths = {
      expr = sopsSecrets {
        name = "example";
        paths.private = "/run/example.key";
      };
      expected = {
        example-public.public = true;
        example-private = {
          mode = "0400";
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
