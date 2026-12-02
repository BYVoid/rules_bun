import { value } from 'fixture:build-plugin-smoke';

if (value !== 'plugin-ok') throw new Error(`unexpected plugin value: ${value}`);
if (process.env.PLUGIN_BUILD_MODE !== 'compiled') {
  throw new Error(`unexpected build define: ${process.env.PLUGIN_BUILD_MODE}`);
}
console.log(value);
