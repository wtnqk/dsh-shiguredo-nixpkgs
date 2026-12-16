/**
 * Keep one host-native Node-API addon in the installed tree.
 *
 * Every platform package under native/system/packages is checked in, so a build
 * produces four addons. The install keeps only the one for the running platform and
 * removes the symlinks that pointed at the others; a dangling symlink fails the
 * stdenv fixup. Run with the workspace root as the working directory.
 */
import fs from 'node:fs'
import { join } from 'node:path'

const PACKAGES = 'native/system/packages'

/** Platform package directory name for a Node platform and architecture. */
function platformPackage(platform, arch) {
  // Linux ships one addon per architecture; the host linker decides the libc variant.
  return platform === 'linux' ? `linux-${arch}` : `${platform}-${arch}`
}

/** Remove scope links whose addon platform package no longer exists. */
function pruneLinks(directory) {
  if (!fs.existsSync(directory)) return
  for (const scopeName of fs.readdirSync(directory)) {
    if (!scopeName.startsWith('@deepseek-ai')) continue
    const scope = join(directory, scopeName)
    if (!fs.statSync(scope).isDirectory()) continue
    for (const entry of fs.readdirSync(scope)) {
      if (!entry.startsWith('node-addon-system-')) continue
      const link = join(scope, entry)
      if (fs.lstatSync(link).isSymbolicLink() && !fs.existsSync(link)) fs.rmSync(link)
    }
  }
}

const wanted = platformPackage(process.platform, process.arch)
for (const name of fs.readdirSync(PACKAGES)) {
  if (name === 'entry' || name === wanted) continue
  fs.rmSync(join(PACKAGES, name), { recursive: true, force: true })
}

pruneLinks(join(PACKAGES, 'entry', 'node_modules'))
pruneLinks(join('node_modules', '.pnpm', 'node_modules'))
for (const name of fs.readdirSync(PACKAGES)) {
  pruneLinks(join(PACKAGES, name, 'node_modules'))
}

// macOS keeps the addon at bin/system.node. Linux builds one per libc under
// bin/glibc and bin/musl, and the addon that runs here is the one matching the libc of
// the Node binary the package ships, which is glibc on every Linux target Nix builds.
const candidates =
  process.platform === 'linux'
    ? [join('glibc', 'system.node'), join('system.node')]
    : [join('system.node')]
const addon = candidates
  .map((relative) => join(PACKAGES, wanted, 'bin', relative))
  .find((path) => fs.existsSync(path))
if (addon === undefined) throw new Error(`dsh: no Node-API addon for ${wanted}`)
console.log(`dsh: native addon ${addon}`)
