import { spawnSync } from 'node:child_process';
import {
  constants,
  copyFileSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  realpathSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs';
import { constants as osConstants } from 'node:os';
import { join, relative, resolve, sep } from 'node:path';

function unresolvable(error) {
  return ['ENOENT', 'ELOOP', 'EACCES', 'ENOTDIR', 'EPERM'].includes(error.code);
}

// Bun resolves imports relative to a module's physical path. Give first-party
// JS/TS files real paths beside their declared fixtures. Keep package links
// anchored in the original rules_js store so transitive imports share identity.
function stageWorkspace(source, destination, stagedDirectories) {
  let physical;
  let entries;
  try {
    physical = realpathSync(source);
    entries = readdirSync(source, { withFileTypes: true });
  } catch (error) {
    if (!unresolvable(error)) throw error;
    symlinkSync(source, destination, 'dir');
    return;
  }
  if (stagedDirectories.has(physical)) {
    symlinkSync(stagedDirectories.get(physical), destination, 'dir');
    return;
  }
  stagedDirectories.set(physical, destination);
  mkdirSync(destination);
  for (const entry of entries) {
    const from = join(source, entry.name);
    const to = join(destination, entry.name);
    if (entry.name === 'node_modules' || entry.name === '.aspect_rules_js') {
      symlinkSync(from, to);
      continue;
    }
    let type = entry;
    if (!type.isDirectory() && !type.isFile() && !type.isSymbolicLink()) {
      type = lstatSync(from);
    }
    if (type.isSymbolicLink()) {
      try {
        type = statSync(from);
      } catch (error) {
        if (!unresolvable(error)) throw error;
        symlinkSync(from, to);
        continue;
      }
    }
    if (type?.isDirectory()) {
      stageWorkspace(from, to, stagedDirectories);
    } else if (type?.isFile() && /\.[cm]?[jt]sx?$/i.test(entry.name)) {
      copyFileSync(from, to, constants.COPYFILE_FICLONE);
    } else {
      symlinkSync(from, to);
    }
  }
}

const { TEST_SRCDIR, TEST_TMPDIR, TEST_WORKSPACE } = process.env;
// The launcher separates declared files from arguments forwarded by Bazel.
const args = process.argv.slice(2);
const separator = args.indexOf('--');
if (separator < 0) throw new Error('bun_test: missing -- separator after test files');
const shard = Number(process.env.TEST_SHARD_INDEX ?? 0);
const shards = Number(process.env.TEST_TOTAL_SHARDS ?? 1);
const filter = process.env.TESTBRIDGE_TEST_ONLY;
// Bun fails a name filter with zero matches. Evaluate it over the whole suite
// on shard zero, since individual files can legitimately have no matches.
const tests = args
  .slice(0, separator)
  .filter((_, index) => (filter ? shard === 0 : index % shards === shard));
if (process.env.TEST_SHARD_STATUS_FILE) writeFileSync(process.env.TEST_SHARD_STATUS_FILE, '');
if (!tests.length) process.exit(0);
const testArgs = [...tests, ...(filter ? ['-t', filter] : []), ...args.slice(separator + 1)];
if (process.env.XML_OUTPUT_FILE) {
  testArgs.push('--reporter=junit', `--reporter-outfile=${process.env.XML_OUTPUT_FILE}`);
}
const stage = mkdtempSync(join(TEST_TMPDIR, 'bun-test-'));
try {
  const workspace = join(TEST_SRCDIR, TEST_WORKSPACE);
  const stagedDirectories = new Map();
  const testRepos = new Set([TEST_WORKSPACE]);
  for (const test of tests) {
    testRepos.add(relative(TEST_SRCDIR, resolve(workspace, test)).split(sep)[0]);
  }
  for (const name of readdirSync(TEST_SRCDIR)) {
    const source = join(TEST_SRCDIR, name);
    const destination = join(stage, name);
    if (testRepos.has(name)) stageWorkspace(source, destination, stagedDirectories);
    else symlinkSync(source, destination);
  }
  const result = spawnSync(process.execPath, ['--no-install', 'test', ...testArgs], {
    cwd: join(stage, TEST_WORKSPACE),
    stdio: 'inherit',
  });
  if (result.error) throw result.error;
  if (result.signal) {
    console.error(`bun test terminated by ${result.signal}`);
    process.exitCode = 128 + osConstants.signals[result.signal];
  } else {
    process.exitCode = result.status ?? 1;
  }
} finally {
  try {
    rmSync(stage, { recursive: true, force: true });
  } catch (error) {
    console.error('bun_test: failed to clean stage', error);
  }
}
