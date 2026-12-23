{ selfLib, ... }:

{
  self.lib.test.testModules.machine =
    { nodes, containers, ... }:
    let
      machines = nodes // containers;
    in
    {
      _module.args = {
        inherit machines;
        machineList = builtins.attrValues machines;
      };

      node.pkgsReadOnly = false;

      defaults =
        { lib, ... }:
        {
          imports = [
            selfLib.nixosModules.default
          ]
          ++ (builtins.attrValues selfLib.test.nixosModules);

          toh.meta.cluster.enable = true;

          # NOTE: the tests run the CLI as root, which only they allow, with the
          # secrets that sops installed on the machine, so that a test of a
          # service needs no OpenBao, and as a script, since nobody answers;
          # root has no login session in a test, so no runtime folder of its
          # own for the private files of the CLI, and /run is root's
          toh.programs.cli.environment = {
            TOH_CLI_ROOT = "true";
            TOH_CLI_SECRET_SOURCE = "sops";
            TOH_CLI_INTERACTION = "script";
            XDG_RUNTIME_DIR = "/run";
          };

          toh.capabilities = builtins.mapAttrs (_: implementation: {
            implementation = lib.mkDefault implementation;
          }) selfLib.test.implementations;
        };
    };

  self.lib.test.nixosModules.machine =
    {
      lib,
      config,
      nodes,
      containers,
      pkgs,
      ...
    }:
    {
      toh.meta.cluster = selfLib.cluster.fromTestNodes (nodes // containers);

      toh.meta.machine.name = config.virtualisation.test.nodeName;
      toh.meta.machine.index = config.virtualisation.test.nodeNumber;
      toh.meta.machine.version = "26.05";

      toh.meta.user.user = "test";
      toh.meta.user.group = "test";
      toh.meta.user.uid = 1000;
      toh.meta.user.gid = 1000;
      toh.meta.user.home = "/home/test";
      toh.meta.user.generatedPassword = lib.mkDefault true;

      users.groups.${config.toh.meta.user.group} = {
        gid = config.toh.meta.user.gid;
      };
      users.users.${config.toh.meta.user.user} = {
        uid = config.toh.meta.user.uid;
        group = config.toh.meta.user.group;
        isNormalUser = true;
        home = config.toh.meta.user.home;
        createHome = true;
      };

      environment.variables = {
        PAGER = "cat";
      };

      environment.systemPackages = [
        pkgs.curl
        pkgs.jq
        pkgs.dig
        pkgs.socat
        pkgs.helix
        pkgs.nushell
        pkgs.usql
      ];
    };
}
