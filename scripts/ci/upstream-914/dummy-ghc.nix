{ haskellNix, system, target, compiler }:
let
  c = import ./compilers.nix { inherit haskellNix system; };
  p = c.targets.${target};
in (import "${haskellNix}/lib/dummy-ghc.nix" {
  pkgs = p.buildPackages;
  ghc = c.ghc p compiler;
  evalPackages = c.targets.native;
}).dummy-ghc
