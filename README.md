# rules_bun

Bazel rules for compiling JavaScript and TypeScript with Bun and running Bun or Vitest tests. The module pins Bun 1.4.5 by SHA-256 and uses Bzlmod. The test suite runs with Bazel 9.1.0.

## Use from a sibling checkout

Add this to the application's `MODULE.bazel`. The module registers its compiler toolchains automatically.

```starlark
bazel_dep(name = "rules_bun", version = "0.1.0")
local_path_override(module_name = "rules_bun", path = "../rules_bun")
```

In the application's `BUILD.bazel`:

```starlark
load("@rules_bun//bun:defs.bzl", "bun_binary", "bun_test")

bun_binary(
    name = "hello",
    entry_point = "hello.ts",
)

bun_test(
    name = "hello_test",
    srcs = ["hello.test.ts"],
    data = ["hello.ts"],
)
```

Use `bazel run //:hello` and `bazel test //:hello_test`. Native Bun tests require a materialized runfiles tree. Source and test launchers require Bash and a worker compatible with the host Bun runtime.

## Rules

| Symbol | Purpose |
| --- | --- |
| `bun_binary` | Compile a standalone executable. Declare imported files in `srcs` or `deps`, build-only inputs in `compile_data`, and runtime files in `data`. |
| `bun_source_binary` | Run a declared entry point and its data from runfiles. Set `purpose = "development"`. |
| `bun_test` | Run explicit test files with Bun's native test runner. Supports fixtures, sharding, name filters and JUnit output. |
| `bun_vitest_test` | Run Vitest under Bun. Supply the consuming project's `node_modules` target and stage the tests and config in `data`. Set `vitest_package` if Vitest lives in a shared workspace package. |
| `bun_vitest_file_tests` | Generate one Vitest target per test file and a Bazel test suite. |

Vitest configs can import the optional Vite runfiles guard from the path in `process.env.BUN_VITEST_RUNFILES_GUARD`. The launcher sets this variable for each Vitest target.

## Cross-compilation

The compiler runs on the Bazel execution platform. Native compilation requires matching target and execution OS and CPU. To build for another supported Bun target, import its runtime in the application's `MODULE.bazel`:

```starlark
bun = use_extension("@rules_bun//bun:extensions.bzl", "bun")
use_repo(bun, "bun_linux_arm64")
```

Set `target = "bun-linux-arm64"` and `compile_runtime = "@bun_linux_arm64//:bin"` on the binary. Both the CLI and plugin compiler use the pinned runtime. Set the Bazel target platform as well when native runfiles need a matching ABI. An explicit target with plugins requires `platform_independent_plugins = True`. Compile actions with a pinned runtime request network isolation where the executor supports it.

## Development

Run `bazel test //...` in this checkout. The suite covers toolchain and plugin behavior, Windows x64 and Linux arm64 binary formats, native test runfiles, and Vitest. Its npm and test-rule dependencies are development-only.
