/**
 * The fork commit this package builds, and the pnpm store hash for its lockfile.
 *
 * pnpm 11 refuses an offline install whose `pnpm-lock.yaml` differs from the fetched store,
 * and the fork changes that lockfile every few commits. `flake.nix` therefore pins the fork
 * input to `rev`; `pnpmDepsHash` describes exactly that commit's lockfile. `nix flake update
 * dsh` moves neither, so a fork commit that changes dependencies fails the build instead of
 * silently using a stale store.
 *
 * `.github/workflows/nix.yml` rewrites both fields together: it reads the fork branch head,
 * derives the store hash for that tree, commits the pair, and builds the result.
 */
{
  /** Commit of shiguredo/deepseek-harness whose tree this package builds. */
  rev = "a18f520c31fbf8016229d641a8070029b21be4b8";

  /** pnpm store hash for the `pnpm-lock.yaml` in that commit. */
  pnpmDepsHash = "sha256-gAL+dbitxJQQC3PQe0r27SB6sKoeIWus0OK53r7N8Eo=";
}
