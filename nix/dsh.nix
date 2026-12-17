/**
  DeepSeek Harness (dsh) built outside nixpkgs.

  The repository is a pnpm workspace: apps/cli emits the `dsh` entry point, the
  workspace libraries stay external imports at runtime, apps/web emits the Web
  assets that `dsh web` serves, and native/system/packages/<platform> carries a
  Node-API addon compiled here from C. The install image therefore keeps the pnpm
  store layout instead of flattening it, because relative `link:` symlinks between
  the workspace packages and the virtual store must stay intact.

  Dependency fetching is a fixed-output derivation, so only the lockfile selects network
  content and the build itself runs with the sandbox enabled. `pnpmDepsHash` covers the
  pnpm store for the exact `pnpm-lock.yaml` in `src`; pnpm 11 refuses an offline install
  whose lockfile differs by even one specifier, so the hash and the lockfile are always
  committed together.
*/
{
  lib,
  stdenv,
  node,
  pnpm,
  makeBinaryWrapper,
  python3,
  cacert,
  expat,
  bubblewrap,
  git,
  pkg-config,
  src,
  version,
  pnpmDepsHash,
  # Normalise the fetched store so its hash does not depend on the fetch host.
  sqlite,
  pnpm-fixup-state-db,
  # Commit the source was taken from. Nix fetches the tree without a .git directory, and
  # the client build stamps the browser metadata with this hash.
  rev ? "0000000",
}:

let
  inherit (stdenv) hostPlatform;

  # pnpm 11 resolves its pinned `packageManager` version from the registry on start,
  # which a sandbox cannot reach; the store was fetched by the `pnpm` passed here, so
  # keep that binary. Both settings mirror nixpkgs' own pnpm fetcher.
  pnpmOfflineConfig = ''
    export pnpm_config_pm_on_fail=ignore
    export pnpm_config_trust_lockfile=true
    export pnpm_config_update_notifier=false
    export pnpm_config_side_effects_cache=false
    # The fixed-output fetcher sandbox carries no system trust store; point TLS at
    # the Nix-provided bundle so the registry certificate verifies.
    export SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt
    export NIX_SSL_CERT_FILE=$SSL_CERT_FILE
  '';

  # `pnpm fetch` writes a content-addressable store that `pnpm install --offline`
  # links from; only this derivation may reach the network. The lockfile marks 840
  # entries with `os`, `cpu`, or `libc`, so an unforced fetch stores whatever the build
  # host matches and the hash changes per platform. `--force` with
  # `force_ignores_platform` stores every platform's tarball, which makes one hash valid
  # everywhere and lets each machine install from it.
  pnpmStore = stdenv.mkDerivation {
    pname = "dsh-pnpm-store";
    inherit version src;

    nativeBuildInputs = [
      node
      pnpm
      sqlite
      pnpm-fixup-state-db
    ];
    # The store is data; post-install scripts that build native code run in the main
    # build, where a compiler is available.
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      ${pnpmOfflineConfig}
      export CI=true
      export HOME=$TMPDIR
      export PNPM_HOME=$TMPDIR/pnpm-home
      if [ ! -f pnpm-lock.yaml ]; then
        echo "dsh: pnpm-lock.yaml is missing from the source" >&2
        exit 1
      fi
      export pnpm_config_force_ignores_platform=true
      pnpm install --force --frozen-lockfile --ignore-scripts --store-dir "$out" --reporter=append-only

      # pnpm's store index records, per stored file, the moment the package was written
      # (`checkedAt`). Every fetch stores a different instant, so the database hashes
      # differently on each run and no fixed-output hash can describe it. Clear that
      # field in every entry and rewrite the entries in key order, which is what
      # nixpkgs' pnpm-fixup-state-db does; the downloaded `files/` tree already matches
      # byte for byte between runs.
      if [ -f "$out/v11/index.db" ]; then
        pnpm-fixup-state-db "$out/v11"
        sqlite3 "$out/v11/index.db" .dump > "$out/v11/index.db.sql"
        # SQLite 3.53 changed blob literals from X'..' to x'..'; normalise back so the
        # dump does not depend on the sqlite version used here.
        sed -i "s/,x'/,X'/g" "$out/v11/index.db.sql"
        rm -f "$out/v11/index.db"
      fi
      rm -f "$out"/v11/index.db-wal "$out"/v11/index.db-shm
      rm -rf "$out"/v11/projects "$out"/v11/tmp
      # Mode depends on the umask of the fetch host.
      find "$out" -type f -name "*-exec" -exec chmod 555 {} +
      find "$out" -type f ! -name "*-exec" -exec chmod 444 {} +
      find "$out" -type d -exec chmod 555 {} +
      runHook postInstall
    '';

    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = pnpmDepsHash;
  };

  # The Node-API addon compiles with the C compiler and reads the headers shipped beside
  # the `node` binary this package runs on.
  nodeHeaders = "${node}/include/node";

  # The Linux sandbox runs the workspace under bubblewrap, which the provider looks up on
  # PATH; the Node-API and Landlock launchers alone do not cover it.
  runtimePath = lib.makeBinPath ([ pnpm ] ++ lib.optionals hostPlatform.isLinux [ bubblewrap ]);

in

stdenv.mkDerivation {
  pname = "dsh";
  inherit version src;

  # The profile loader reaches Node's internal modules through node-addon-require-builtin,
  # which decodes V8 machine code that a toolchain-built Node does not match
  # (Unsupported/no-getter). The patch prefers a plain require when the launcher passes
  # --expose-internals, which the wrapper below always does.
  patches = [ ./patches/expose-internals.patch ];

  nativeBuildInputs = [
    node
    pnpm
    sqlite
    makeBinaryWrapper
    python3
    git
    pkg-config
  ];

  buildInputs = lib.optionals hostPlatform.isLinux [ expat ];

  # The build reads the fetched store and compiles; no network remains. pnpm opens its
  # store index with SQLite write access, so configurePhase copies the read-only store
  # into $TMPDIR and installs from that copy.
  env = {
    CI = "true";
    DSH_PNPM_STORE_SOURCE = "${pnpmStore}";
    # Overridden in configurePhase with the writable copy pnpm installs from.
    npm_config_store_dir = "${pnpmStore}";
    npm_config_offline = "true";
    npm_config_ignore_scripts = "true";
    npm_config_update_notifier = "false";
    npm_config_fund = "false";
    npm_config_audit = "false";
    NODE_OPTIONS = "--max-old-space-size=8192";
    # The native build locates Node-API headers beside the running binary.
    npm_config_nodedir = "${node}";
    SSL_CERT_FILE = "${cacert}/etc/ssl/certs/ca-bundle.crt";
    SYSTEM_NODE_HEADERS = nodeHeaders;
    DSH_CLIENT_COMMIT_HASH = rev;
  };

  configurePhase = ''
    runHook preConfigure
    # A fresh tree: the derivation input carries no node_modules and no artifacts.
    find . -name node_modules -prune -exec rm -rf {} +
    rm -rf apps/web/dist apps/cli/lib apps/cli/docs
    find . -name '*.tsbuildinfo' -delete

    ${pnpmOfflineConfig}
    export HOME=$TMPDIR
    export PNPM_HOME=$TMPDIR/pnpm-home
    # pnpm keeps its package index in SQLite and opens it read-write; a store output of
    # a derivation is read-only, so install from a writable copy.
    storeCopy=$TMPDIR/pnpm-store
    cp -a "$DSH_PNPM_STORE_SOURCE" "$storeCopy"
    # Store outputs are mode 0444/0555; SQLite also needs to create its journal beside
    # index.db, so widen the copy rather than only adding owner write.
    chmod -R u+rwX "$storeCopy"
    # The fetched store carries the package index as a reproducible SQL dump; pnpm needs
    # the database back.
    if [ -f "$storeCopy/v11/index.db.sql" ]; then
      sqlite3 "$storeCopy/v11/index.db" < "$storeCopy/v11/index.db.sql"
      rm -f "$storeCopy/v11/index.db.sql"
    fi
    export npm_config_store_dir=$storeCopy
    pnpm install \
      --offline \
      --frozen-lockfile \
      --ignore-scripts \
      --store-dir "$npm_config_store_dir" \
      --reporter=append-only
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    # `build:artifacts` emits the libraries, the CLI bundle, and the Web assets, and
    # checks the aggregate programs against them. The checks and the Desktop bundles
    # need no extra tooling but do consume build time; keep them, because a build that
    # type-checks nothing can ship a broken bundle.
    pnpm run build:artifacts
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    # Keep only this host's Node-API addon; see the script for why the links matter.
    node ${./install-native-system.mjs}

    # The whole workspace is the runtime tree: apps/cli resolves the workspace
    # libraries through their relative `link:` entries in node_modules.
    store=$out/lib/dsh
    mkdir -p "$store" "$out/bin"
    cp -a . "$store"/

    # Drop build residue that the runtime never reads.
    rm -f "$store"/.pnpm-debug.log 2>/dev/null || true
    find "$store" -name '*.tsbuildinfo' -delete
    find "$store" -name '.DS_Store' -delete

    # --expose-internals lets the patched resolver reach Node's internals with a plain
    # require instead of the addon, which cannot decode a toolchain-built Node.
    makeBinaryWrapper "${node}/bin/node" "$out/bin/dsh" \
      --argv0 dsh \
      --add-flags "--expose-internals" \
      --add-flags "$store/apps/cli/lib/bin.js" \
      --prefix PATH : "${runtimePath}" \
      --set-default SYSTEM_NODE_HEADERS "${nodeHeaders}"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    version=$("$out/bin/dsh" --version)
    if [ "$version" != "${version}" ]; then
      echo "dsh: --version reported $version, expected ${version}" >&2
      exit 1
    fi
    runHook postInstallCheck
  '';

  # The installed tree is referenced by node's module resolution paths, not by the
  # Nix patch shebang logic; keep the store's own interpreter.
  dontPatchShebangs = true;
  # Keep the pnpm symlinks that make the workspace resolvable.
  dontStrip = true;

  # The tree holds the whole pnpm workspace: about 170000 entries and 12000 symlinks
  # linking back into `node_modules/.pnpm`. Every fixup hook that walks it (reference
  # scanning, patchShebangs, strip) costs hours on this tree and changes nothing the
  # runtime reads, so keep the installed output as built and only remove the build
  # references that the store would otherwise retain.
  dontFixup = true;

  meta = {
    description = "DeepSeek Harness agent runtime and Web GUI (shiguredo fork)";
    longDescription = ''
      The `dsh` command line and Web application of the DeepSeek Harness fork maintained
      by Shiguredo. The CLI keeps its workspace packages as external modules, so the
      install carries the full built workspace rather than a single bundle.
    '';
    homepage = "https://github.com/deepseek-harness/deepseek-harness";
    license = lib.licenses.mit;
    mainProgram = "dsh";
    platforms = [
      "aarch64-darwin"
      "x86_64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
  };
}
