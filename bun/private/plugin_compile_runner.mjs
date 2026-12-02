import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { readFileSync } from 'node:fs';

const [, , configPath, execroot] = process.argv;
if (!configPath || !execroot) {
  throw new Error('usage: plugin_compile_runner.mjs <config.json> <execroot>');
}

const config = JSON.parse(readFileSync(configPath, 'utf8'));
const plugins = [];
for (const pluginPath of config.plugins) {
  const module = await import(pathToFileURL(resolve(process.cwd(), pluginPath)).href);
  const plugin = module.default;
  if (!plugin || typeof plugin !== 'object' || typeof plugin.setup !== 'function') {
    throw new Error(`Bun build plugin ${pluginPath} must default-export a BunPlugin`);
  }
  plugins.push(plugin);
}

const define = {};
for (const value of config.define) {
  const separator = value.indexOf('=');
  if (separator <= 0)
    throw new Error(`invalid Bun define ${JSON.stringify(value)}; expected key=value`);
  define[value.slice(0, separator)] = value.slice(separator + 1);
}

const crossCompileTarget = config.target.startsWith('bun-') ? config.target : undefined;
const compile = {
  outfile: resolve(execroot, config.outfile),
  ...(config.compileRuntime ? { executablePath: resolve(execroot, config.compileRuntime) } : {}),
  ...(config.compileExecArgv.length > 0 ? { execArgv: config.compileExecArgv } : {}),
  ...(crossCompileTarget ? { target: crossCompileTarget } : {}),
};
const result = await Bun.build({
  entrypoints: [resolve(process.cwd(), config.entryPoint)],
  target: crossCompileTarget ? 'bun' : config.target,
  compile,
  plugins,
  external: config.external,
  define,
  minify: config.minify,
  bytecode: config.bytecode,
  ...(config.sourcemap ? { sourcemap: config.sourcemap } : {}),
  throw: false,
});

if (!result.success) {
  for (const message of result.logs) console.error(message);
  process.exit(1);
}
