{
  # NOTE: no test deploys, so the machines get a source that stands in for
  # one and does not change with the code; the path of this flake would put
  # the whole repository into the CLI of every machine, so every commit, even
  # one that only touches the docs, would make every test new
  self.lib.test.testModules.source = {
    defaults.toh.meta.source = {
      flake = "path:/var/empty";
      hash = "test";
    };
  };
}
