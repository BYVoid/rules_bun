import { expect, test } from 'bun:test';
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, openSync, writeSync, closeSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';

async function bytes(file: Bun.BunFile, offset: number, length: number): Promise<Buffer> {
  const buffer = Buffer.from(await file.slice(offset, offset + length).arrayBuffer());
  expect(buffer.length).toBe(length);
  return buffer;
}

async function textDigest(path: string): Promise<string> {
  const file = Bun.file(path);
  const peOffset = (await bytes(file, 0x3c, 4)).readUInt32LE();
  const coff = await bytes(file, peOffset, 24);
  expect(coff.toString('ascii', 0, 4)).toBe('PE\0\0');
  expect(coff.readUInt16LE(4)).toBe(0x8664);
  const count = coff.readUInt16LE(6);
  const start = peOffset + 24 + coff.readUInt16LE(20);
  for (let i = 0; i < count; i++) {
    const section = await bytes(file, start + i * 40, 40);
    if (section.toString('ascii', 0, 8) !== '.text\0\0\0') continue;
    const size = section.readUInt32LE(16);
    const offset = section.readUInt32LE(20);
    expect(size).toBeGreaterThan(0);
    expect(offset + size).toBeLessThanOrEqual(file.size);
    const hash = new Bun.CryptoHasher('sha256');
    for await (const chunk of file.slice(offset, offset + size).stream()) hash.update(chunk);
    return hash.digest('hex');
  }
  throw new Error(`Missing .text section in ${path}`);
}

test('preserves the pinned Windows x64 machine code', async () => {
  expect(await textDigest(process.env.WINDOWS_OUTPUT!)).toBe(await textDigest(process.env.WINDOWS_RUNTIME!));
});

test('produces a Linux arm64 executable', async () => {
  const header = await bytes(Bun.file(process.env.LINUX_OUTPUT!), 0, 20);
  expect([...header.subarray(0, 6)]).toEqual([0x7f, 0x45, 0x4c, 0x46, 2, 1]);
  expect(header.readUInt16LE(18)).toBe(183);
});

test('embeds the supplied Windows runtime', async () => {
  const tmp = mkdtempSync(join(process.env.TEST_TMPDIR!, 'marked-runtime-'));
  try {
    const runtime = join(tmp, 'runtime.exe');
    copyFileSync(process.env.WINDOWS_RUNTIME!, runtime);
    const original = 'This program cannot be run in DOS mode';
    const marker = Buffer.from('pinned plugin runtime fixture'.padEnd(original.length));
    const offset = (await bytes(Bun.file(runtime), 0, 512)).indexOf(original);
    expect(offset).toBeGreaterThanOrEqual(0);
    const fd = openSync(runtime, 'r+');
    try {
      writeSync(fd, marker, 0, marker.length, offset);
    } finally {
      closeSync(fd);
    }
    const output = join(tmp, 'plugin.exe');
    const config = join(tmp, 'config.json');
    await Bun.write(config, JSON.stringify({
      compileRuntime: runtime,
      entryPoint: resolve(process.env.ENTRY!),
      outfile: output,
      target: 'bun-windows-x64',
      plugins: [resolve(process.env.PLUGIN!)],
      external: [],
      define: ["process.env.PLUGIN_BUILD_MODE='compiled'"],
      compileExecArgv: [],
    }));
    execFileSync(process.execPath, ['--no-install', resolve(process.env.PLUGIN_RUNNER!), config, tmp], { cwd: tmp });
    expect(await bytes(Bun.file(output), offset, marker.length)).toEqual(marker);
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});
