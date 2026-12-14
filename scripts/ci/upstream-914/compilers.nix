{ haskellNix, system, evalSystem ? system }:
let
  pkgs = haskellNix.legacyPackages.${system};
  cross = crossSystem: import pkgs.path {
    inherit system crossSystem;
    inherit (pkgs) overlays;
    config = pkgs.config // { allowUnfree = true; };
  };
  examples = pkgs.lib.systems.examples;
in {
  targets =
    if pkgs.stdenv.hostPlatform.isLinux
      then {
        native = pkgs;
        musl64 = pkgs.pkgsCross.musl64;
        aarch64-multiplatform = pkgs.pkgsCross.aarch64-multiplatform;
        mingwW64 = pkgs.pkgsCross.mingwW64;
        aarch64-android = cross examples.aarch64-android-prebuilt;
        armv7a-android = cross examples.armv7a-android-prebuilt;
      }
      else { native = pkgs; };
  ghc = p: name:
    let g = p.buildPackages.haskell-nix.compiler.${name};
    in g.evalWith.${evalSystem} or (g.override { inherit evalSystem; });
}
