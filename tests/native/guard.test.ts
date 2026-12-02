import { expect, test } from 'vitest';

test('runs Vitest with the staged guard', () => {
  expect(process.versions.bun).toBeTruthy();
});
