{ haskellNix, system, evalSystem ? system }:
let
  c = import ./compilers.nix { inherit haskellNix system evalSystem; };
  names = [ "ghc9124" "ghc9141" "ghc9142" ];
  drv = x: let r = builtins.tryEval x.drvPath; in if r.success then r.value else "error";
  entries = p: builtins.listToAttrs (builtins.concatMap (n: [
    { name = n; value = drv (c.ghc p n); }
    { name = "${n}-small"; value = drv (c.ghc p n).smallAddressSpace; }
  ]) names);
in builtins.mapAttrs (_: entries) c.targets
