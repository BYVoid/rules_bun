import { spawnSync } from 'node:child_process';
import {
  copyFileSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  rmSync,
  statSync,
  symlinkSync,
} from 'node:fs';
import { dirname, resolve } from 'node:path';

const [, , manifestPath, ...buildArgs] = process.argv;
const execroot = process.cwd();
const stageDir = mkdtempSync(resolve(execroot, 'bun-compile-'));

function copyInputs() {
  for (const line of readFileSync(manifestPath, 'utf8').split(/\r?\n/)) {
    if (!line) {
      continue;
    }
    const [srcPath, stagePath] = line.split('\t');
    const dest = resolve(stageDir, stagePath);
    mkdirSync(dirname(dest), { recursive: true });
    const preserveSymlink = isNodeModulesDirectoryLink(resolve(execroot, srcPath), stagePath);
    if (preserveSymlink) {
      linkDirectory(readlinkSync(resolve(execroot, srcPath)), dest);
      continue;
    }
    stageEntry(resolve(execroot, srcPath), dest);
  }
}

function linkDirectory(target, dest) {
  rmSync(dest, { force: true, recursive: true });
  // Windows junctions accept absolute directory paths without symlink privileges.
  if (process.platform === 'win32') {
    symlinkSync(resolve(dirname(dest), target), dest, 'junction');
  } else {
    symlinkSync(target, dest, 'dir');
  }
}

// Stage one manifest entry.
//
// Directories in the manifest are whole packages from the rules_js npm store
// (and other Bazel tree artifacts). Deep-copying them rewrote the entire store
// into the temporary compile tree — 37k files / 356 MB for a binary that
// bundles 119 modules — and that copy, not Bun, was 99% of every BunCompile
// action. Pointing at them with a symlink instead costs one syscall per
// package. It is the same thing rules_js does for `node_modules/<pkg>` (which
// this runner has always preserved as a symlink), so Bun resolves through the
// store exactly as it does when running out of the output tree.
//
// Plain files are still copied: the entry point and first-party sources must be
// real files at their staged paths, because Bun resolves a module's siblings
// from where the module actually lives.
function stageEntry(srcPath, dest) {
  // statSync follows symlinks, matching the `dereference: true` this replaced.
  if (statSync(srcPath).isDirectory()) {
    linkDirectory(srcPath, dest);
    return;
  }
  rmSync(dest, { force: true, recursive: true });
  copyFileSync(srcPath, dest);
}

function isNodeModulesDirectoryLink(srcPath, stagePath) {
  return (
    stagePath.split('/').includes('node_modules') &&
    lstatSync(srcPath).isSymbolicLink() &&
    statSync(srcPath).isDirectory()
  );
}

function rewritePathArg(flag, value) {
  return [flag, resolve(execroot, value)];
}

try {
  copyInputs();

  const forwardedArgs = [];
  for (let index = 0; index < buildArgs.length; index += 1) {
    const arg = buildArgs[index];
    if (arg === '__RULES_BUN_EXECROOT__') {
      forwardedArgs.push(execroot);
      continue;
    }
    if (arg.startsWith('__RULES_BUN_EXECROOT_PATH__')) {
      forwardedArgs.push(resolve(execroot, arg.slice('__RULES_BUN_EXECROOT_PATH__'.length)));
      continue;
    }
    if (arg === '--outfile' && index + 1 < buildArgs.length) {
      forwardedArgs.push(...rewritePathArg(arg, buildArgs[index + 1]));
      index += 1;
      continue;
    }
    forwardedArgs.push(arg);
  }

  const result = spawnSync(process.execPath, forwardedArgs, {
    cwd: stageDir,
    env: {
      ...process.env,
      BUN_INSTALL_NO_TRACK: '1',
      DO_NOT_TRACK: '1',
      NO_COLOR: '1',
      NODE_ENV: 'production',
    },
    stdio: 'inherit',
  });
  if (result.error) {
    throw result.error;
  }
  process.exitCode = typeof result.status === 'number' ? result.status : 1;
} finally {
  rmSync(stageDir, { recursive: true, force: true });
}
