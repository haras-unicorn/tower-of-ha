{ selfLib, ... }:

{
  self.nixosModules.services-garage-apps = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.garage;

        inherit
          (selfLib.apps.ofCapability config {
            service = "garage";
            capability = "s3";
            extend =
              { name, ... }:
              {
                garageUser = cfg.users.${name};
              };
          })
          mergeByClusterApps
          mergeByMachineApps
          ;
      in
      {
        toh.meta.s3.buckets = mergeByMachineApps (
          {
            name,
            garageUser,
            ...
          }:
          {
            ${name} = {
              keyId = garageUser.keyId;
              secretKey = garageUser.secretKey;
            };
          }
        );

        toh.services.garage.users = lib.mkMerge [
          (mergeByMachineApps (
            {
              name,
              group,
              user,
              ...
            }:
            {
              ${name} = {
                installSecrets = true;
                inherit group user;
              };
            }
          ))
          (mergeByClusterApps (
            {
              name,
              group,
              user,
              ...
            }:
            {
              ${name} = {
                generateSecrets = true;
                inherit group user;
              };
            }
          ))
        ];
      };
  };
}
