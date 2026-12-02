import { expect, test } from 'bun:test';
import { createRequire } from 'node:module';
import { join } from 'node:path';

test('resolves a generated fixture relative to the test module', async () => {
  const fixture = Bun.file(new URL('./generated.txt', import.meta.url));
  expect((await fixture.text()).trim()).toBe('generated');
});

test('opens generated data using a rootpath in env', async () => {
  expect((await Bun.file(process.env.GENERATED_FIXTURE).text()).trim()).toBe('generated');
});

test('shares the installed package instance and its transitive dependencies', () => {
  const installed = createRequire(
    join(process.env.TEST_SRCDIR, process.env.TEST_WORKSPACE, 'tests/native/root.cjs'),
  );
  expect(require('vitest/package.json')).toBe(installed('vitest/package.json'));
  const fromPackage = createRequire(require.resolve('vitest/package.json'));
  expect(fromPackage('@vitest/expect/package.json').name).toBe('@vitest/expect');
});
