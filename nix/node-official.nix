/**
  Official Node.js binary for one platform.

  nixpkgs builds Node against a fixed set of shared system libraries, and
  `node-addon-require-builtin` — which dsh loads before any profile starts — patches V8 by
  matching machine-code patterns of the official Node release. Those patterns do not occur
  in a nixpkgs Node build of either 24 or 26, so a profile cannot boot there
  ("Unsupported/no-getter"). This package installs the upstream binary instead, which is the
  build the addon supports.

  `source` is `{ version, platform }` where `platform` is the nodejs.org asset suffix; the
  caller hashes the tarball.
*/
{
  lib,
  stdenvNoCC,
  autoPatchelfHook,
  stdenv,
  version,
  platform,
  src,
}:
stdenvNoCC.mkDerivation {
  pname = "node-official";
  inherit version src;

  nativeBuildInputs = lib.optionals stdenvNoCC.hostPlatform.isLinux [ autoPatchelfHook ];
  buildInputs = lib.optionals stdenvNoCC.hostPlatform.isLinux [ stdenv.cc.cc.lib ];

  dontConfigure = true;
  dontBuild = true;
  # The binary is already stripped and signed on Darwin; do not rewrite it.
  dontStrip = true;
  dontPatchShebangs = true;
  # The archive root is `node-v<version>-<platform>/`, so unpack into a directory and
  # install its contents.
  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    root="$(echo node-*/)"
    mkdir -p $out
    cp -a "$root". $out/
    # npm's bundled node-gyp wrappers reference the tarball path; they are unused here.
    rm -rf $out/lib/node_modules/npm/node_modules/node-gyp 2>/dev/null || true
    runHook postInstall
  '';

  meta = {
    description = "Official Node.js binary used to run dsh in Nix";
    homepage = "https://nodejs.org/";
    license = lib.licenses.mit;
    mainProgram = "node";
    platforms = [
      "aarch64-darwin"
      "x86_64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
  };
}
