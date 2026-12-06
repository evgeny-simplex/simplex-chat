{ haskellNix, compiler, system }:
let
  android26 = final: prev: {
    pkgsCross = prev.pkgsCross // {
      aarch64-android-prebuilt = import prev.path {
        inherit system;
        inherit (prev) overlays;
        config = prev.config // { allowUnfree = true; };
        crossSystem = prev.lib.systems.examples.aarch64-android-prebuilt // { androidSdkVersion = "26"; };
      };
      armv7a-android-prebuilt = import prev.path {
        inherit system;
        inherit (prev) overlays;
        config = prev.config // { allowUnfree = true; };
        crossSystem = prev.lib.systems.examples.armv7a-android-prebuilt // { androidSdkVersion = "26"; };
      };
    };
  };
  pkgs = haskellNix.legacyPackages.${system}.appendOverlays [ android26 ];
  ghc = p:
    let g = p.buildPackages.haskell-nix.compiler.${compiler};
    in g.evalWith.${system} or (g.override { evalSystem = system; });
in {
  native = ghc pkgs;
  native-small = (ghc pkgs).smallAddressSpace;
  musl64 = ghc pkgs.pkgsCross.musl64;
  musl32 = ghc pkgs.pkgsCross.musl32;
  aarch64-musl = ghc pkgs.pkgsCross.aarch64-multiplatform-musl;
  mingwW64 = ghc pkgs.pkgsCross.mingwW64;
  aarch64-android = (ghc pkgs.pkgsCross.aarch64-android-prebuilt).smallAddressSpace;
  armv7a-android = (ghc pkgs.pkgsCross.armv7a-android-prebuilt).smallAddressSpace;
}
