# Local packages, exposed as pkgs.<name> through nixpkgs.overlays.
final: prev: {
  openchamber = final.callPackage ./openchamber.nix { };
  pi-roam = final.callPackage ./pi-roam.nix { };
}
