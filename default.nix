{ ... }: {
	perSystem = { pkgs, lib, config, ... }: {	
		packages.default = config.packages.ergo-ops;
		packages.ergo-ops = pkgs.callPackage
			({
				lib,
				zig,
				stdenv,
			}: stdenv.mkDerivation (finalAttrs: {
				pname = "ergo-ops";
				version = "0.0.1";

				src = lib.fileset.toSource {
					root = ./.;
					fileset = lib.fileset.unions [
						./src
						./build.zig
						./build.zig.zon
					];
				};
						
				nativeBuildInputs = [ zig.hook ];

				zigDeps = zig.fetchDeps {
					inherit (finalAttrs) pname version src;
					fetchAll = true;
					hash = "sha256-CvILlzloWj+VmPP/Hdo4TCk/mj8+lunPhpCUOZVVyKo=";
				};

				# Make dependencies available in Zig's package cache.
  				postConfigure = ''
    				ln -s ${finalAttrs.zigDeps} "$ZIG_GLOBAL_CACHE_DIR/p"
  				'';

				meta = {
					mainProgram = "ergo-ops";
				};
			})) { };
		
		devShells.default = pkgs.mkShell {
			inputsFrom = [ config.packages.ergo-ops ];
		};
	};
}
