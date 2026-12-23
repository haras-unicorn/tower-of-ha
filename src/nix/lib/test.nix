{ selfLib, ... }:

{
  # NOTE: tests are not flake checks, because `nix flake check` evaluates all
  # of them in one process, which takes tens of GB; `dev test` runs them one
  # process each
  self.lib.test.makeNixosTest = module: {
    value = _: {
      imports = [ module ] ++ (builtins.attrValues selfLib.test.testModules);
    };
  };

  /**
    The implementation that the tests pick for each capability.
  */
  self.lib.test.implementations = {
    actions = "forgejo-runner";
    alerts = "alertmanager";
    alerts-chat = "matrix-alertmanager-receiver";
    chat = "synapse";
    database = "patroni";
    dns = "coredns";
    email = "maddy";
    filesystem = "cephfs";
    git = "forgejo";
    kv = "valkey";
    ldap = "lldap";
    leasing = "etcd";
    metrics = "prometheus";
    oidc = "authelia";
    proxy = "envoy";
    s3 = "garage";
    secrets = "openbao";
    shell = "openssh";
    share = "samba";
    time = "chronyd";
    vpn = "easytier";
    webchat = "element";
  };
}
