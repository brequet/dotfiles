# Pi Roam — Earendil's shared agent workspace (alpha). On Linux upstream only
# ships a server: the official installer drops three tarballs per build into
# ~/.local/share/pi/install (a bundled Node, the pi-env machine agent and the
# Pi Roam build) and links ~/.local/bin/pi-roam to the build's launcher. Repack
# the same pieces in the store and keep upstream's layout, because the launcher
# and Pi Roam itself find node and pi-env by relative path from the build.
# Upstream has no stable release/version of its own: the build id is the
# version. The manifest at
# https://dl.earendil.com/pi-roam/stable/manifest.json names the current build,
# its node/pi-env versions and the sha256 of each piece, so bumping means
# updating version and the three hashes (nix-update can't drive it).
{
  autoPatchelfHook,
  fetchurl,
  lib,
  stdenv,
  makeWrapper,
}:

let
  version = "202612211633";
  nodeVersion = "v26.15.1";
  piEnvVersion = "1.10.0-build.${version}";

  src = fetchurl {
    url = "https://dl.earendil.com/pi-roam/stable/files/pi-roam-${version}.tar.gz";
    hash = "sha256-LN8s9G65ZpTsUUGflTSto0lDjqZJ7edu4JGp5X3THCI=";
  };
  nodeSrc = fetchurl {
    url = "https://dl.earendil.com/pi-roam/stable/files/node-${nodeVersion}-esbuild-0.28.2-linux-x64-atomic-5d56a4356945d72d0279f4c3.tar.gz";
    hash = "sha256-XVakNWlF1y0CefTDY5EDo5PdfRl1C92wAzI54ppUyL8=";
  };
  piEnvSrc = fetchurl {
    url = "https://dl.earendil.com/pi-roam/stable/files/pi-env-${piEnvVersion}-linux-x64.tar.gz";
    hash = "sha256-4rAAGpxpMm/cYtz7v0G9gUeSgJEYUmO+HXSV2UV5G1s=";
  };
in
stdenv.mkDerivation {
  pname = "pi-roam";
  inherit version;

  # Upstream's fetchurl is the versioned one so nix-update-style tooling and
  # `nix build .#pi-roam` see a src, but all three pieces are unpacked below.
  inherit src;

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  # Prebuilt node/pi-env binaries; keep them byte-identical apart from the
  # interpreter/RPATH rewriting autoPatchelfHook does.
  dontStrip = true;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  # node ships libatomic.so.1 beside it ($ORIGIN/../lib); pi-env is static.
  buildInputs = [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib/pi-roam/node $out/lib/pi-roam/pi-env $out/lib/pi-roam/build
    tar -xzf ${nodeSrc} -C $out/lib/pi-roam/node
    mkdir -p $out/lib/pi-roam/pi-env
    tar -xzf ${piEnvSrc} -C $out/lib/pi-roam/pi-env
    tar -xzf ${src} -C $out/lib/pi-roam/build
    chmod -R u+w $out/lib/pi-roam

    # Same relative links the upstream installer creates: the launcher runs
    # build/node/bin/node and Pi Roam looks for pi-env/<platform>-<arch>/pi-env.
    ln -s ../node $out/lib/pi-roam/build/node
    ln -s ../pi-env $out/lib/pi-roam/build/pi-env

    mkdir -p $out/bin
    ln -s ../lib/pi-roam/build/bin/pi-roam $out/bin/pi-roam

    runHook postInstall
  '';

  meta = {
    description = "Shared space to craft agentic apps (Pi Roam alpha server)";
    license = lib.licenses.mit;
    mainProgram = "pi-roam";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
