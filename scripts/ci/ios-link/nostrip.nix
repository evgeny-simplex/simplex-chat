{ flake }:
let
  drv = (builtins.getFlake flake).hydraJobs.aarch64-darwin."aarch64-darwin-ios:lib:simplex-chat";
  postInstall = builtins.replaceStrings [ "strip -x $pkg" ] [ "true $pkg" ] drv.postInstall;
in
assert postInstall != drv.postInstall;
drv.overrideAttrs (_: { inherit postInstall; })
