"""Bun compiler toolchain declarations."""

load("//bun/private:platforms.bzl", "BUN_PLATFORMS")

_BUN_TOOLCHAIN_TYPE = Label("//bun/toolchains:type")

def _bun_toolchain_impl(ctx):
    return [platform_common.ToolchainInfo(
        bun = ctx.file.bun,
        constraints = [target[platform_common.ConstraintValueInfo] for target in ctx.attr.constraints],
    )]

_bun_toolchain = rule(
    implementation = _bun_toolchain_impl,
    attrs = {
        "bun": attr.label(mandatory = True, allow_single_file = True, cfg = "exec"),
        "constraints": attr.label_list(providers = [platform_common.ConstraintValueInfo]),
    },
)

def declare_bun_toolchains():
    """Declare one compiler toolchain for each pinned execution platform."""
    for name, _, os, cpu in BUN_PLATFORMS:
        constraints = ["@platforms//os:" + os, "@platforms//cpu:" + cpu]
        _bun_toolchain(
            name = name + "_impl",
            tags = ["manual"],
            bun = "@bun_" + name + "//:bun",
            constraints = constraints,
        )
        native.toolchain(
            name = name,
            exec_compatible_with = constraints,
            toolchain = ":" + name + "_impl",
            toolchain_type = _BUN_TOOLCHAIN_TYPE,
            tags = ["manual"],
        )
