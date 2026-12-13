# dsh-shiguredo-nixpkgs

Nix packaging for the **Shiguredo fork** of DeepSeek Harness: [shiguredo/deepseek-harness](https://github.com/shiguredo/deepseek-harness).

This repository tracks that fork and nothing else. It does not follow the upstream DeepSeek Harness repository, which is not public, and the fork carries no `flake.nix` of its own, so the Nix definitions live here and consume the fork as a source input.

The input names the fork's default branch, `shiguredo`, explicitly rather than relying on whatever the repository HEAD points at.

## What it tracks

The `shiguredo` branch of the fork, which is its default branch and moves frequently. `nix/pnpm-deps.nix` pins the commit that is built, and the `Nix` workflow moves that pin to the branch head on a schedule. Running this flake builds the pinned commit; to pick up fork commits that landed since the last scheduled run, build or `nix run` again after the workflow has advanced the pin.

## Use it

```console
$ nix run github:wtnqk/dsh-shiguredo-nixpkgs
```

Open the Web interface:

```console
$ nix run github:wtnqk/dsh-shiguredo-nixpkgs -- --profile web
```

Or add it to another flake:

```nix
{
  inputs.dsh-shiguredo-nixpkgs.url = "github:wtnqk/dsh-shiguredo-nixpkgs";
}
```

`packages.<system>.dsh` is the CLI; `packages.<system>.default` is the same derivation. `nix develop` opens a shell with the runtime Node and pnpm.

## What it builds

`pnpm run build:artifacts` runs in a sandbox over the fork's source, and the whole workspace installs under `$out/lib/dsh`. The CLI keeps its workspace packages as external imports at runtime and resolves them through pnpm `link:` entries, so the pnpm store layout has to survive installation.

pnpm dependencies come from the fork's `pnpm-lock.yaml` through a fixed-output derivation, so the build itself has no network.

## Runtime Node

The package runs the official Node.js binary, not nixpkgs' `nodejs`. `dsh` loads `node-addon-require-builtin` before any profile starts, and that addon patches V8 by matching machine-code patterns of the official Node release. nixpkgs builds Node against a fixed set of shared system libraries, and a nixpkgs Node 24 or 26 does not contain those patterns, so a profile fails with `Unsupported/no-getter` and `dsh: host preparation failed`. `nix/node-official.nix` installs the upstream tarball instead, pinned per platform in `flake.nix`.

## Following the fork

`nix/pnpm-deps.nix` pins the fork commit and the pnpm store hash for that commit's lockfile. The two must describe the same tree: pnpm 11 refuses an offline install whose lockfile differs from the fetched store by one specifier, and the fork changes its lockfile every few commits.

The `Nix` workflow runs on a schedule, resolves the fork branch head, derives the store hash for it, commits the pair, and then builds every platform. A fork commit that changes dependencies therefore cannot leave the pin stale.

To move the pin by hand:

```console
$ git ls-remote https://github.com/shiguredo/deepseek-harness refs/heads/shiguredo
```

Set `rev` to that commit, seed `pnpmDepsHash` with `sha256-AAAA…`, run `nix build .#dsh`, and copy the `got:` value from the hash mismatch into `nix/pnpm-deps.nix`.

## Platforms

`aarch64-darwin`, `x86_64-darwin`, `aarch64-linux`, and `x86_64-linux`.

nixpkgs is pinned to `nixos-26.05` because 26.11 drops `x86_64-darwin`, which the fork still ships a prebuilt addon for. Moving to a newer branch drops that output.

## CI

The `Nix` workflow polls the fork branch every two hours. A run resolves the branch head; when it already matches the pin, the run publishes the host platform to the binary cache and skips the full matrix, so polling often does not build four platforms often. When the head has moved, the run re-derives the store hash, commits the new pin, and then validates every platform.

To update on demand instead of waiting, run the workflow from the Actions tab (the **Run workflow** button) or with the CLI:

```console
$ gh workflow run nix.yml --repo wtnqk/dsh-shiguredo-nixpkgs
```

A manual run moves the pin when the fork has advanced. Set the `all-platforms` input to `true` to validate every platform on a machine that has no new pin.

GitHub does not guarantee scheduled workflows run on time; a busy queue delays them, and GitHub disables a schedule after 60 days without repository activity. A manual dispatch is unaffected by either.

The pin commit is pushed back to the branch the run started from, which needs `contents: write`. A protected default branch rejects that push, and the job fails with the pin left for a maintainer to move.

Set the repository secret `CACHIX_AUTH_TOKEN` to a write token, and optionally the variable `DSH_NIX_CACHE` to the cache name (default `dsh-shiguredo`). Without the token the builds still run; only the cache upload is skipped.

The Linux outputs are built only in CI; locally they need a Linux builder.
