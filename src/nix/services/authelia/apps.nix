{ selfLib, ... }:

{
  self.nixosModules.services-authelia-apps = {
    flake = true;
    value =
      {
        lib,
        config,
        ...
      }:
      let
        cfg = config.toh.services.authelia;

        name = "authelia";
        owner = name;
        group = name;

        proxyUrl = selfLib.endpoints.endpoint.toUrl config.toh.meta.proxies.authelia.endpoint { };

        inherit
          (selfLib.apps.ofCapability config {
            service = "authelia";
            capability = "oidc";
            extend = { index, ... }: { inherit index; };
          })
          mergeByClusterApps
          mergeByMachineApps
          ;
      in
      {
        toh.capabilities.oidc.clients = mergeByMachineApps (
          { name, redirectUris, ... }:
          {
            ${name} = {
              clientId = name;
              clientSecret = config.toh.meta.sops.secrets."authelia-oidc-${name}-secret-plaintext".path;
              issuerUrl = proxyUrl;
              inherit redirectUris;
            };
          }
        );

        services.authelia.instances.authelia = lib.mkIf cfg.enable {
          settings.identity_providers.oidc.clients = mergeByClusterApps (
            {
              name,
              redirectUris,
              pkce,
              ...
            }:
            [

              (lib.mkMerge [
                {
                  client_id = name;
                  client_name = name;
                  client_secret = ''{{ secret "${
                    config.toh.meta.sops.secrets."authelia-oidc-${name}-secret".path
                  }" }}'';
                  public = false;
                  redirect_uris = redirectUris;
                  id_token_signed_response_alg = "ES256";
                  scopes = [
                    "openid"
                    "profile"
                    "email"
                    "groups"
                    "offline_access"
                  ];
                  grant_types = [
                    "refresh_token"
                    "authorization_code"
                  ];
                  response_types = [ "code" ];
                }
                (lib.mkIf pkce {
                  require_pkce = true;
                  pkce_challenge_method = "S256";
                })
              ])
            ]
          );
        };

        toh.meta.sops.secrets = lib.mkMerge [
          (mergeByClusterApps (
            { name, ... }:
            {
              "authelia-oidc-${name}-secret" = {
                inherit owner group;
                mode = "0400";
              };
            }
          ))
          (mergeByMachineApps (
            { name, ... }@app:
            {
              "authelia-oidc-${name}-secret-plaintext" = {
                owner = app.user;
                group = app.group;
                mode = "0400";
              };

            }
          ))
        ];

        toh.meta.cryl.machine = lib.mkMerge [
          (mergeByClusterApps (
            { name, ... }:
            [
              {
                "authelia-${name}-secret" = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/authelia-oidc-${name}-secret";
                        to = "authelia-oidc-${name}-secret";
                      };
                    }
                  ];
                };
              }
            ]
          ))
          (mergeByMachineApps (
            { name, ... }:
            [
              {
                "authelia-${name}-secret-plaintext" = {
                  generations = [
                    {
                      generator = "copy";
                      arguments = {
                        from = "cluster/authelia-oidc-${name}-secret-plaintext";
                        to = "authelia-oidc-${name}-secret-plaintext";
                      };
                    }
                  ];
                };
              }
            ]
          ))
        ];

        toh.meta.cryl.cluster = mergeByClusterApps (
          { name, ... }:
          [
            {
              "authelia-${name}" = {
                generations = [
                  {
                    generator = "password";
                    arguments = {
                      public = "authelia-oidc-${name}-secret";
                      private = "authelia-oidc-${name}-secret-plaintext";
                      length = 64;
                    };
                  }
                ];
              };
            }
          ]
        );
      };
  };
}
