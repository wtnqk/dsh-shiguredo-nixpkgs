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
  rev = "22ade1cca4a9d64387b355214fa70086b9ddebb9";

  /** pnpm store hash for the `pnpm-lock.yaml` in that commit. */
  pnpmDepsHash = "sha256-KUqe25CU3ErHoekGgd1TMNqi//FQ/lMMHWQgh6kONO8=";
}
