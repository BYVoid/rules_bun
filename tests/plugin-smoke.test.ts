import { expect, test } from 'bun:test';
import { execFileSync } from 'node:child_process';
import { resolve } from 'node:path';

test('runs the compiled plugin binary', () => {
  const binary = resolve(process.env.PLUGIN_BINARY!);
  expect(execFileSync(binary, { encoding: 'utf8' }).trim()).toBe('plugin-ok');
});
