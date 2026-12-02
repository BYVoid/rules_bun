"""Bazel tests for suites written with Bun's native test runner."""

load(":test_launcher.bzl", "SH_TOOLCHAIN", "test_executable")

_MODULE_EXTENSIONS = [".js", ".jsx", ".mjs", ".cjs", ".ts", ".tsx", ".mts", ".cts"]

def _test_path(file):
    # Bazel starts tests in the main workspace's runfiles directory. The
    # explicit ./ makes even a root-level filename a path to Bun, not a filter.
    return "'./{}'".format(file.short_path.replace("'", "'\\''"))

def _bun_test_impl(ctx):
    tests = ctx.files.srcs
    if not tests:
        fail("{}: srcs must contain at least one test file".format(ctx.label))
    for test in tests:
        if "." + test.extension not in _MODULE_EXTENSIONS or any([test.basename.endswith(ext) for ext in [".d.ts", ".d.cts", ".d.mts"]]):
            fail("{}: srcs contains {} (expected a test module); put fixtures and helpers in data".format(ctx.label, test.short_path))
    bun = ctx.executable._bun
    launcher = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.expand_template(
        template = ctx.file._launcher,
        output = launcher,
        is_executable = True,
        substitutions = {
            "{{BUN}}": _test_path(bun),
            "{{STAGE_TEST}}": _test_path(ctx.file._stage_test),
            "{{TESTS}}": " ".join([_test_path(test) for test in tests]),
        },
    )
    runfiles = ctx.runfiles(files = [launcher, bun, ctx.file._stage_test] + tests + ctx.files.data).merge_all([
        target[DefaultInfo].default_runfiles
        for target in ctx.attr.srcs + ctx.attr.data
    ])
    return [
        DefaultInfo(executable = test_executable(ctx, launcher), runfiles = runfiles),
        RunEnvironmentInfo(
            environment = {k: ctx.expand_location(v, ctx.attr.data + ctx.attr.srcs) for k, v in ctx.attr.env.items()},
            inherited_environment = ctx.attr.env_inherit,
        ),
    ]

bun_test = rule(
    implementation = _bun_test_impl,
    test = True,
    toolchains = [SH_TOOLCHAIN],
    doc = """Run declared test modules with Bun. The working directory and import.meta
paths are in a temporary staged workspace. TEST_SRCDIR and RUNFILES_DIR refer
to Bazel's original runfiles. Staged writes (including snapshots) are discarded
after execution; write retained artifacts to TEST_UNDECLARED_OUTPUTS_DIR.
Import each workspace module consistently through its package name or its staged
relative path. Mixing both can load two instances of the same module.
Directory aliases share the first staged location. A module reached through an
alias resolves parent-relative imports and fixtures from that location. Put
shared fixtures inside the aliased directory to make all aliases equivalent.

The launcher reserves HOME, XDG_CACHE_HOME, NO_COLOR, DO_NOT_TRACK and
BUN_INSTALL_NO_TRACK for test isolation. Other env and env_inherit values are
passed through. A name filter runs once on shard zero across all listed files;
Bun reports a failure if the filter matches zero tests in the target.""",
    attrs = {
        "env": attr.string_dict(
            doc = "Use $(rootpath :label) for files opened from the staged working directory. " +
                  "$(rlocationpath :label) is relative to TEST_SRCDIR. Execroot paths do not resolve from the stage.",
        ),
        "env_inherit": attr.string_list(),
        "srcs": attr.label_list(allow_files = _MODULE_EXTENSIONS, mandatory = True, doc = "Test modules passed to bun test."),
        "data": attr.label_list(allow_files = True, doc = "Imported modules, fixtures, and other runfiles."),
        "_stage_test": attr.label(
            default = "//bun/private:stage_native_test.mjs",
            allow_single_file = True,
        ),
        "_launcher": attr.label(
            default = "//bun/private:native_test_launcher.sh.tpl",
            allow_single_file = True,
        ),
        "_bun": attr.label(
            default = "@bun_host//:bun",
            executable = True,
            cfg = "target",
            allow_single_file = True,
        ),
    },
)
