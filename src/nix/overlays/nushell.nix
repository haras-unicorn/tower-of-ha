{
  self.overlays.overlays.nushell = {
    value = final: _prev: {
      writeNushellApplication =
        {
          name,
          runtimeInputs ? [ ],
          text ? "",
          includePath ? null,
        }:
        let
          pkgs = final;

          path = builtins.concatStringsSep "\n  " (builtins.map (input: "`${input}/bin`") runtimeInputs);

          # NOTE: the kernel passes everything after the interpreter in a
          # shebang as one argument, so the include path is one argument with
          # its value after `=`
          includeFlag = pkgs.lib.optionalString (includePath != null) " --include-path=${includePath}";

          wrapped = pkgs.writeText "${name}-wrapped.nu" ''
            #!${pkgs.lib.getExe pkgs.nushell}${includeFlag}

            $env.PATH ++= [
              ${path}
            ]

            ${text}
          '';
        in
        pkgs.runCommand name
          {
            nativeBuildInputs = [ pkgs.nushell ];
            meta.mainProgram = name;
          }
          ''
            nu${includeFlag} --commands "nu-check --debug ${wrapped}"
            mkdir -p $out/bin
            cp ${wrapped} $out/bin/${name}
            chmod +x $out/bin/${name}
          '';
    };
  };
}
