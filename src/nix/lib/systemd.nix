let
  /**
    The settings of a unit that needs the given units: it starts after them,
    and it stops when one of them stops.
  */
  dependsOn = units: {
    requires = units;
    after = units;
  };

  /**
    The settings of a unit that the given units pull in, and that needs them:
    starting one of them starts it too, after them, and it stops when one of
    them stops.
  */
  follows =
    units:
    dependsOn units
    // {
      wantedBy = units;
    };

  /**
    The settings of a unit that is up exactly while the given units are, like
    a readiness target: they pull it in, it comes up after them, and it goes
    down as soon as one of them is not running.
  */
  boundTo = units: {
    wantedBy = units;
    bindsTo = units;
    after = units;
  };
in
{
  self.lib.systemd = {
    inherit dependsOn follows boundTo;
  };

  self.unitTests.systemd = {
    test-depends-on = {
      expr = dependsOn [ "a.target" ];
      expected = {
        requires = [ "a.target" ];
        after = [ "a.target" ];
      };
    };

    test-follows = {
      expr = follows [ "a.target" ];
      expected = {
        wantedBy = [ "a.target" ];
        requires = [ "a.target" ];
        after = [ "a.target" ];
      };
    };

    test-bound-to = {
      expr = boundTo [ "a.service" ];
      expected = {
        wantedBy = [ "a.service" ];
        bindsTo = [ "a.service" ];
        after = [ "a.service" ];
      };
    };
  };
}
