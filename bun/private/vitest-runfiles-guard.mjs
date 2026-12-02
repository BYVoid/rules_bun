// Vite plugin: fail loudly when a module resolves outside the test's staged
// runfiles.
//
// Vite realpaths every resolved id, so ids land in the real bazel-out/bin
// tree. That tree also holds every OTHER target's outputs and the orphaned
// outputs of deleted rules (Bazel never cleans those), so two failure modes
// hide there: a missing data/srcs dependency "works" because some other build
// materialized the file, and a stale orphan (e.g. a pre-refactor compiled .js
// next to its .ts) silently replaces the staged source.
//
// The guard re-resolves each import and, when the result lies under
// bazel-out/*/bin, requires the same workspace-relative file to exist in this
// test's runfiles. Staged files pass (the symlink points at the same bin
// file); unstaged ones throw with the owning-dependency hint. Paths under
// node_modules are exempt on purpose: third-party resolution relies on
// realpath to collapse pnpm store links to one module instance, and store
// content is delivered whole-package anyway.
//
// bun_vitest_test exposes this module through BUN_VITEST_RUNFILES_GUARD.
import { existsSync } from 'node:fs';

const BIN_MARKER = /bazel-out\/[^/]+\/bin\//;

export function bazelRunfilesGuard() {
  const testSrcdir = process.env.TEST_SRCDIR;
  const workspace = process.env.TEST_WORKSPACE || '_main';
  // No-op outside `bazel test`, and under manifest-only runfiles (the
  // launcher's rlocation supports that mode, but there is no tree to check
  // staged paths against, so guarding would false-flag every module).
  if (!testSrcdir || !existsSync(`${testSrcdir}/${workspace}`)) {
    return { name: 'bazel-runfiles-guard' };
  }
  return {
    name: 'bazel-runfiles-guard',
    enforce: 'pre',
    async resolveId(source, importer, options) {
      const resolved = await this.resolve(source, importer, { ...options, skipSelf: true });
      if (!resolved || resolved.external) return resolved;
      const id = resolved.id.split('?')[0];
      if (!id.startsWith('/') || id.includes('/node_modules/')) return resolved;
      const marker = id.match(BIN_MARKER);
      if (!marker) return resolved;
      const workspaceRelative = id.slice(marker.index + marker[0].length);
      const staged = `${testSrcdir}/${workspace}/${workspaceRelative}`;
      if (!existsSync(staged)) {
        throw new Error(
          `bazel-runfiles-guard: "${source}"${importer ? ` (imported from ${importer})` : ''} ` +
            `resolved to ${id}, but ${workspaceRelative} is not staged in this test's runfiles. ` +
            `Either the test target is missing the :srcs/data dependency that owns the file, ` +
            `or the resolved file is a stale bazel-out orphan of a deleted rule.`,
        );
      }
      return resolved;
    },
  };
}
