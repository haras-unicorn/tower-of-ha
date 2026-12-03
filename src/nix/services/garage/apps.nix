{ selfLib, ... }:

{
  self.nixosModules.services-garage-apps = {
    flake = true;
    value =
      { config, ... }:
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
          mergeByMachineApps
          mergeAppUsers
          ;
      in
      {
        toh.capabilities.s3.buckets = mergeByMachineApps (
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

        toh.services.garage.users = mergeAppUsers [
          "group"
          "user"
        ];
      };
  };
}
