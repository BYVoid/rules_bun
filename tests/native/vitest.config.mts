import { pathToFileURL } from 'node:url';

const { bazelRunfilesGuard } = await import(pathToFileURL(process.env.BUN_VITEST_RUNFILES_GUARD!).href);
export default { plugins: [bazelRunfilesGuard()] };
