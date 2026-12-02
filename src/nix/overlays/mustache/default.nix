{
  self.overlays.overlays.mustache = {
    deps = [ "nushell" ];
    value = final: _prev: {
      mustacheRenderer = final.tohPackages.writeNushellApplication {
        name = "mustache-renderer";
        runtimeInputs = [ final.mo ];
        text = builtins.readFile ./renderer.nu;
      };
    };
  };
}
