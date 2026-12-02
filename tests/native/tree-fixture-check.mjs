import { expect, test } from 'bun:test';
import { fixture } from './fixture_tree/read-fixture.mjs';

test('resolves a fixture from a module inside a tree artifact', async () => {
  expect((await Bun.file(fixture).text()).trim()).toBe('source neighbor');
});
