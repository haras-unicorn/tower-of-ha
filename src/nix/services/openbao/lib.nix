{
  self.lib.implementations.openbao = {
    capabilities = [ "secrets" ];
    options = { };
  };

  self.lib.services.openbao = {
    user = "openbao";
    group = "openbao";
  };
}
