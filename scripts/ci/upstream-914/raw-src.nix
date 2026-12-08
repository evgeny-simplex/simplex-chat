{ haskellNix, system, target, compiler }:
let c = import ./compilers.nix { inherit haskellNix system; };
in (c.ghc c.targets.${target} compiler).raw-src
