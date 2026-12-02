const { bazelRunfilesGuard } = await import(process.env.BUN_VITEST_RUNFILES_GUARD!);
export default { plugins: [bazelRunfilesGuard()] };
