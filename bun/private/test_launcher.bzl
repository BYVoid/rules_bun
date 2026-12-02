"""Expose a generated Bash test script as a Bazel test executable."""

SH_TOOLCHAIN = Label("@rules_shell//shell:toolchain_type")

def test_executable(ctx, script):
    shell = ctx.toolchains[SH_TOOLCHAIN]
    if not shell.launcher:
        return script

    # Bazel's Windows test runner starts a native executable. Use the same
    # launcher format as sh_test so arguments reach the generated Bash script.
    exe = ctx.actions.declare_file(ctx.label.name + ".exe")
    info = ctx.actions.args().use_param_file("%s", use_always = True).set_param_file_format("multiline")
    info.add("binary_type=Bash")
    info.add(ctx.workspace_name, format = "workspace_name=%s")
    # Resolve the script through the Windows manifest. Bazel supplies the
    # materialized test tree separately through TEST_SRCDIR when enabled.
    info.add("symlink_runfiles_enabled=0")
    info.add(shell.path, format = "bash_bin_path=%s")
    path = script.short_path
    info.add(path[3:] if path.startswith("../") else ctx.workspace_name + "/" + path, format = "bash_file_rlocationpath=%s")
    ctx.actions.run(
        executable = shell.launcher_maker,
        inputs = [shell.launcher],
        outputs = [exe],
        arguments = [shell.launcher.path, info, exe.path],
        toolchain = SH_TOOLCHAIN,
    )
    return exe
