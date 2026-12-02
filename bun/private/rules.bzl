"""Bun compilation, source launchers and Vitest rules."""

load(":test_launcher.bzl", "SH_TOOLCHAIN", "test_executable")

_BUN_TOOLCHAIN_TYPE = Label("//bun/toolchains:type")

def _stage_path(file):
    short_path = file.short_path.replace("\\", "/")
    if short_path.startswith("../"):
        return "external/" + short_path[3:]
    return short_path

def _collect_files(targets):
    return [target[DefaultInfo].files for target in targets]

def _collect_runfiles(targets):
    return [target[DefaultInfo].default_runfiles.files for target in targets]

def _add_flag(args, flag, enabled):
    if enabled:
        args.add(flag)

def _add_flag_value(args, flag, value):
    if value:
        args.add(flag)
        args.add(value)

def _add_flag_values(args, flag, values):
    for value in values:
        _add_flag_value(args, flag, value)

def _shell_quote(value):
    return "'" + str(value).replace("'", "'\"'\"'") + "'"

def _runfiles_path(file):
    # External short_paths start with "../<repo>/": prefixing the workspace
    # name again produced "<repo>/../<repo>/bun" — a path that normalizes
    # fine on a real tree but never matches a runfiles MANIFEST key.
    if file.short_path.startswith("../"):
        return file.short_path[3:]
    workspace_name = file.owner.workspace_name
    if workspace_name:
        return "{}/{}".format(workspace_name, file.short_path)
    return "_main/{}".format(file.short_path)

def _file_path(file):
    return file.path

def _bun_binary_impl(ctx):
    if ctx.attr.build_plugins and ctx.attr.build_flags:
        fail("{}: build_flags cannot be used with build_plugins".format(ctx.label))
    if ctx.attr.build_plugins and (ctx.attr.target.startswith("bun-") or ctx.file.compile_runtime) and not ctx.attr.platform_independent_plugins:
        fail("{}: build_plugins with an explicit Bun platform or runtime require platform_independent_plugins; native adapters must use a matching Bazel target platform".format(ctx.label))
    compiler = ctx.toolchains[_BUN_TOOLCHAIN_TYPE]
    if not ctx.attr.target.startswith("bun-") and not all([
        ctx.target_platform_has_constraint(constraint)
        for constraint in compiler.constraints
    ]):
        fail("{}: native Bun compilation requires matching execution and target OS/CPU; select a matching execution platform or set an explicit Bun target and compile_runtime".format(ctx.label))
    if ctx.attr.target.startswith("bun-"):
        runtime_repo = "bun_" + ctx.attr.target[len("bun-"):].replace("-", "_")
        expected_runtime = Label("@{}//:bin".format(runtime_repo))
        if not ctx.file.compile_runtime or ctx.file.compile_runtime.owner.repo_name != expected_runtime.repo_name:
            fail("{}: {} requires compile_runtime from @{}//:bin".format(ctx.label, ctx.attr.target, runtime_repo))
    elif ctx.file.compile_runtime:
        fail("{}: compile_runtime requires an explicit bun-<os>-<cpu> target".format(ctx.label))
    output_name = ctx.label.name

    # An unqualified compile target uses the platform of the Bun executable.
    windows_output = ctx.attr.target.startswith("bun-windows-") or (
        not ctx.attr.target.startswith("bun-") and compiler.bun.basename == "bun.exe"
    )
    if windows_output and not output_name.lower().endswith(".exe"):
        output_name += ".exe"
    output = ctx.actions.declare_file(output_name)
    input_manifest = ctx.actions.declare_file(ctx.label.name + "_bun_compile.inputs")

    compile_targets = ctx.attr.srcs + ctx.attr.deps + ctx.attr.compile_data + ctx.attr.build_plugins
    transitive_inputs = (
        _collect_files(compile_targets) +
        _collect_runfiles(compile_targets)
    )
    if ctx.attr.node_modules:
        transitive_inputs.append(ctx.attr.node_modules[DefaultInfo].files)

    direct_inputs = ctx.files.srcs + ctx.files.compile_data + [
        ctx.file.entry_point,
    ]
    if ctx.attr.stage_data_for_compile:
        direct_inputs += ctx.files.data
    all_inputs = depset(
        direct = direct_inputs,
        transitive = transitive_inputs,
    )
    sorted_inputs = sorted(all_inputs.to_list(), key = _file_path)

    ctx.actions.write(
        output = input_manifest,
        content = "".join([
            "{}\t{}\n".format(file.path, _stage_path(file))
            for file in sorted_inputs
        ]),
    )

    build_args = ctx.actions.args()
    compile_runner_inputs = [ctx.file._compile_runner, input_manifest]
    if ctx.file.compile_runtime:
        compile_runner_inputs.append(ctx.file.compile_runtime)
    if ctx.attr.build_plugins:
        plugin_files = []
        for plugin in ctx.attr.build_plugins:
            files = plugin[DefaultInfo].files.to_list()
            if len(files) != 1:
                fail("bun_binary build plugin {} must provide exactly one file, got {}".format(plugin.label, len(files)))
            plugin_files.append(_stage_path(files[0]))
        plugin_config = ctx.actions.declare_file(ctx.label.name + "_bun_compile.plugins.json")
        ctx.actions.write(
            output = plugin_config,
            content = json.encode({
                "bytecode": ctx.attr.bytecode,
                "compileExecArgv": ctx.attr.compile_exec_argv,
                "compileRuntime": ctx.file.compile_runtime.path if ctx.file.compile_runtime else None,
                "define": ctx.attr.define,
                "entryPoint": _stage_path(ctx.file.entry_point),
                "external": ctx.attr.external,
                "minify": ctx.attr.minify,
                "outfile": output.path,
                "plugins": plugin_files,
                "sourcemap": ctx.attr.sourcemap,
                "target": ctx.attr.target,
            }),
        )

        # The driver is a Bun script. Keep runtime auto-install disabled just
        # like the direct `bun build --no-install` path below.
        build_args.add("--no-install")
        build_args.add("__RULES_BUN_EXECROOT_PATH__" + ctx.file._plugin_compile_runner.path)
        build_args.add("__RULES_BUN_EXECROOT_PATH__" + plugin_config.path)

        # staged_compile_runner replaces this after it captures the action's
        # real execroot and before it changes cwd to the isolated source tree.
        build_args.add("__RULES_BUN_EXECROOT__")
        compile_runner_inputs += [ctx.file._plugin_compile_runner, plugin_config]
    else:
        build_args.add("build")
        build_args.add("--compile")
        build_args.add("--no-install")
        build_args.add("--target")
        build_args.add(ctx.attr.target)
        if ctx.file.compile_runtime:
            build_args.add("--compile-executable-path")
            build_args.add("__RULES_BUN_EXECROOT_PATH__" + ctx.file.compile_runtime.path)
        _add_flag(build_args, "--minify", ctx.attr.minify)
        _add_flag(build_args, "--bytecode", ctx.attr.bytecode)
        _add_flag_value(build_args, "--sourcemap", ctx.attr.sourcemap)
        _add_flag_values(build_args, "--define", ctx.attr.define)
        _add_flag_values(build_args, "--external", ctx.attr.external)
        _add_flag_values(build_args, "--compile-exec-argv", ctx.attr.compile_exec_argv)
        build_args.add_all(ctx.attr.build_flags)
        build_args.add("--outfile")
        build_args.add(output.path)
        build_args.add(_stage_path(ctx.file.entry_point))

    ctx.actions.run(
        executable = compiler.bun,
        execution_requirements = {"block-network": "1"} if ctx.file.compile_runtime else {},
        arguments = [
            "--bun",
            ctx.file._compile_runner.path,
            input_manifest.path,
            build_args,
        ],
        inputs = depset(
            direct = compile_runner_inputs,
            transitive = [all_inputs],
        ),
        outputs = [output],
        mnemonic = "BunCompile",
        progress_message = "Compiling {} with Bun".format(ctx.label),
        toolchain = _BUN_TOOLCHAIN_TYPE,
    )

    runfiles = ctx.runfiles(files = ctx.files.data).merge_all([
        target[DefaultInfo].default_runfiles
        for target in ctx.attr.data
    ])

    return [
        DefaultInfo(
            executable = output,
            files = depset([output]),
            runfiles = runfiles,
        ),
    ]

def _bun_source_binary_impl(ctx):
    output = ctx.actions.declare_file(ctx.label.name)
    bun_path = _runfiles_path(ctx.executable._bun)
    entry_point_path = _runfiles_path(ctx.file.entry_point)
    ctx.actions.expand_template(
        template = ctx.file._source_launcher_template,
        output = output,
        substitutions = {
            "{{BUN_PATH}}": bun_path,
            "{{ENTRY_POINT}}": entry_point_path,
            "{{PACKAGE_DEPTH}}": str(len(ctx.label.package.split("/"))) if ctx.label.package else "0",
        },
        is_executable = True,
    )
    runtime_targets = ctx.attr.data
    runfiles = ctx.runfiles(
        files = [ctx.file.entry_point, ctx.executable._bun] + ctx.files.data,
    ).merge_all([
        target[DefaultInfo].default_runfiles
        for target in runtime_targets
    ])
    return [DefaultInfo(executable = output, runfiles = runfiles)]

bun_source_binary = rule(
    implementation = _bun_source_binary_impl,
    attrs = {
        "entry_point": attr.label(mandatory = True, allow_single_file = True),
        "data": attr.label_list(allow_files = True),
        "purpose": attr.string(
            mandatory = True,
            values = ["development"],
            doc = "Required acknowledgement that source launchers are not production artifacts.",
        ),
        "_bun": attr.label(
            default = "@bun_host//:bun",
            executable = True,
            cfg = "exec",
            allow_single_file = True,
        ),
        "_source_launcher_template": attr.label(
            default = "//bun/private:source_binary_launcher.sh.tpl",
            allow_single_file = True,
        ),
    },
    executable = True,
)

bun_binary = rule(
    implementation = _bun_binary_impl,
    attrs = {
        "entry_point": attr.label(
            mandatory = True,
            allow_single_file = [".ts", ".js", ".mjs", ".cjs"],
        ),
        "srcs": attr.label_list(allow_files = True),
        "deps": attr.label_list(),
        "data": attr.label_list(allow_files = True),
        "compile_data": attr.label_list(
            allow_files = True,
            doc = "Files needed only while Bun compiles; unlike data, these " +
                  "are not runtime runfiles.",
        ),
        "stage_data_for_compile": attr.bool(
            default = True,
            doc = "Also stage runtime data for compilation. Disable when " +
                  "srcs, deps, and compile_data fully describe the compile graph.",
        ),
        "node_modules": attr.label(),
        "target": attr.string(
            default = "bun",
            values = ["bun", "bun-darwin-arm64", "bun-windows-x64", "bun-linux-arm64", "bun-linux-x64", "node", "browser"],
        ),
        "compile_runtime": attr.label(allow_single_file = True, doc = "Pinned target Bun executable for offline cross-compilation."),
        "build_flags": attr.string_list(),
        "platform_independent_plugins": attr.bool(
            doc = "Allow an explicit compile target/runtime with plugins that do not select platform-specific bindings.",
        ),
        "build_plugins": attr.label_list(
            allow_files = [".js", ".mjs", ".ts"],
            cfg = "exec",
            doc = "BunPlugin modules used only while bundling. Each label must " +
                  "provide exactly one file that default-exports a BunPlugin.",
        ),
        "define": attr.string_list(),
        "external": attr.string_list(),
        "minify": attr.bool(default = False),
        "sourcemap": attr.string(
            default = "",
            values = ["", "linked", "inline", "external"],
        ),
        "bytecode": attr.bool(default = False),
        "compile_exec_argv": attr.string_list(),
        "_compile_runner": attr.label(
            default = "//bun/private:staged_compile_runner.mjs",
            allow_single_file = True,
        ),
        "_plugin_compile_runner": attr.label(
            default = "//bun/private:plugin_compile_runner.mjs",
            allow_single_file = True,
        ),
    },
    executable = True,
    toolchains = [_BUN_TOOLCHAIN_TYPE],
)

def _bun_vitest_test_impl(ctx):
    executable = ctx.actions.declare_file(ctx.label.name)
    requested_package = ctx.attr.package
    if requested_package == ".":
        requested_package = ""
    package_dir = requested_package if ctx.attr.package else ctx.label.package
    vitest_package_dir = ctx.attr.vitest_package

    if ctx.attr.package:
        workspace_reference = "_main/{}/package.json".format(package_dir) if package_dir else "_main/package.json"
        workspace_parent_depth = 0
    else:
        # package_dir itself is the logical cwd. The launcher materializes that
        # directory from manifest entries when Bazel provides no runfiles tree,
        # preserving relative config/test paths without any package manifest.
        workspace_reference = "_main/{}".format(package_dir) if package_dir else "_main"
        workspace_parent_depth = 0

    vitest_args = ["run"] + ctx.attr.patterns + ctx.attr.vitest_args

    # Opt-in (junit_xml): the launcher adds vitest's JUnit reporter (real
    # per-test ms durations) at $XML_OUTPUT_FILE so Bazel does not synthesize
    # a coarse whole-second test.xml. Off by default — naming
    # --reporter=junit forces vitest to serialize results across the pool,
    # which surfaces DataCloneError on targets with non-cloneable errors.
    # Naming --reporter=junit also drops vitest's implicit console reporter,
    # so re-add the default one when the target sets none.
    junit_reporters = ""
    if ctx.attr.junit_xml:
        has_reporter = False
        for arg in vitest_args:
            if arg.startswith("--reporter"):
                has_reporter = True
                break
        junit_reporters = "--reporter=junit" if has_reporter else "--reporter=default --reporter=junit"

    runfiles = ctx.runfiles(
        files = ctx.files.data + ctx.files.runtime_data + [
            ctx.executable._bun,
            executable,
            # Staged for every target so vitest configs can install the
            # runfiles guard via BUN_VITEST_RUNFILES_GUARD without
            # each test declaring the file.
            ctx.file._vitest_runfiles_guard,
        ],
        transitive_files = depset(
            transitive = [
                ctx.attr.node_modules[DefaultInfo].files,
            ],
        ),
    ).merge_all([
        target[DefaultInfo].default_runfiles
        for target in ctx.attr.runtime_data
    ])

    ctx.actions.expand_template(
        output = executable,
        template = ctx.file._vitest_launcher_template,
        is_executable = True,
        substitutions = {
            "{{BUN_PATH}}": _runfiles_path(ctx.executable._bun),
            "{{GUARD_PATH}}": _runfiles_path(ctx.file._vitest_runfiles_guard),
            "{{ENV}}": "".join([
                "export {}={}\n".format(key, _shell_quote(value))
                for key, value in ctx.attr.env.items()
            ]),
            "{{PACKAGE_DIR}}": package_dir,
            "{{VITEST_PACKAGE_DIR}}": vitest_package_dir,
            "{{WORKSPACE_PARENT_DEPTH}}": str(workspace_parent_depth),
            "{{WORKSPACE_REFERENCE}}": workspace_reference,
            "{{VITEST_ARGS}}": " ".join([_shell_quote(arg) for arg in vitest_args]),
            "{{JUNIT_REPORTERS}}": junit_reporters,
        },
    )

    return [
        DefaultInfo(
            executable = test_executable(ctx, executable),
            runfiles = runfiles,
        ),
    ]

def bun_vitest_file_tests(
        name,
        data,
        node_modules,
        package = None,
        config = "vitest.bun.config.ts",
        test_files = None,
        test_file_globs = None,
        vitest_args = None,
        env = None,
        **kwargs):
    """One bun_vitest_test per test file plus a `name` test_suite.

    Uses direct-data staging (`data` is shared by every generated target and must
    list everything the tests import — bun_vitest_test does not carry
    js_library deps) and no --passWithNoTests, so a pattern that matches
    nothing fails instead of green-skipping.
    """
    package_dir = package or native.package_name()
    subdir = ""
    if native.package_name() != package_dir:
        if not native.package_name().startswith(package_dir + "/"):
            fail("bun_vitest_file_tests: package %r is not an ancestor of %r; patterns would point at wrong paths" % (package_dir, native.package_name()))
        subdir = native.package_name()[len(package_dir) + 1:]

    # Shared staging lists legitimately overlap — sometimes as ":srcs" vs
    # "//pkg:srcs" for the same target — so collapse on canonical form
    # (duplicate labels error in attrs).
    seen = {}
    deduped = []
    for target in data:
        canonical = target
        if type(target) == "string":
            if target.startswith(":"):
                canonical = "//" + native.package_name() + target
            elif target.startswith("//") and ":" not in target:
                canonical = target + ":" + target.rsplit("/", 1)[-1]
        if canonical not in seen:
            seen[canonical] = True
            deduped.append(target)

    tests = []
    for test_file in test_files or native.glob(
        test_file_globs or ["**/*.test.ts", "**/*.spec.ts"],
        allow_empty = True,
    ):
        if test_file.endswith(".test.ts"):
            test_stem = test_file[:-len(".test.ts")]
        elif test_file.endswith(".spec.ts"):
            test_stem = test_file[:-len(".spec.ts")]
        else:
            fail("bun_vitest_file_tests only supports *.test.ts and *.spec.ts files: %s" % test_file)
        test_name = test_stem.replace("/", "_").replace("-", "_").replace(".", "_") + "_test"
        pattern = "%s/%s" % (subdir, test_file) if subdir else test_file
        bun_vitest_test(
            name = test_name,
            data = deduped,
            env = env or {},
            node_modules = node_modules,
            package = package_dir,
            patterns = [pattern],
            vitest_args = [
                "--no-cache",
                "--pool=forks",
                "--config",
                config,
            ] + (vitest_args or []),
            **kwargs
        )
        tests.append(":%s" % test_name)

    if not tests:
        fail("bun_vitest_file_tests: no test files matched in %s — an empty suite would pass silently" % native.package_name())

    native.test_suite(
        name = name,
        tests = tests,
    )

bun_vitest_test = rule(
    implementation = _bun_vitest_test_impl,
    attrs = {
        "patterns": attr.string_list(),
        "vitest_args": attr.string_list(),
        "package": attr.string(),
        "vitest_package": attr.string(
            default = "",
            doc = "Workspace-relative package containing the staged Vitest node_modules link.",
        ),
        "junit_xml": attr.bool(
            default = False,
            doc = "Emit vitest's JUnit report (real per-test ms durations) " +
                  "at $XML_OUTPUT_FILE instead of Bazel's synthesized " +
                  "whole-second test.xml.",
        ),
        "data": attr.label_list(allow_files = True),
        "runtime_data": attr.label_list(
            doc = "Executables whose complete default runfiles must be staged. " +
                  "Use this instead of data when a test launches another Bazel " +
                  "binary; data stages only the target's direct files.",
        ),
        "env": attr.string_dict(),
        "node_modules": attr.label(mandatory = True),
        "_bun": attr.label(
            default = "@bun_host//:bun",
            executable = True,
            cfg = "exec",
            allow_single_file = True,
        ),
        "_vitest_launcher_template": attr.label(
            default = "//bun/private:vitest_test_launcher.sh.tpl",
            allow_single_file = True,
        ),
        "_vitest_runfiles_guard": attr.label(
            default = "//bun/private:vitest-runfiles-guard.mjs",
            allow_single_file = True,
        ),
    },
    test = True,
    toolchains = [SH_TOOLCHAIN],
)
