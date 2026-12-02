"""Download SHA-pinned Bun releases for the host and compiler platforms."""

load("@bazel_tools//tools/build_defs/repo:utils.bzl", "maybe")
load("//bun/private:platforms.bzl", "BUN_PLATFORMS")

_DEFAULT_BUN_VERSION = "1.4.5"
_BUN_RELEASE_URL = "https://github.com/oven-sh/bun/releases/download/bun-v{version}/bun-{platform}.zip"

_KNOWN_BUN_SHA256 = {
    "1.3.14": {
        "darwin-aarch64": "d8b96221828ad6f97ac7ac0ab7e95872341af763001e8803e8267652c2652620",
        "darwin-x64": "4183df3374623e5bab315c547cfa0974533cd457d86b73b639f7a87974cd6633",
        "windows-aarch64": "89841f5a57f2348b67ec0839b718f4bf4ea7d07c371c9ba4b77b6c790f918953",
        "windows-x64": "0a0620930b6675d7ba440e81f4e0e00d3cfbe096c4b140d3fff02205e9e18922",
        "linux-aarch64": "a27ffb63a8310375836e0d6f668ae17fa8d8d18b88c37c821c65331973a19a3b",
        "linux-x64": "951ee2aee855f08595aeec6225226a298d3fea83a3dcd6465c09cbccdf7e848f",
    },
    "1.4.4": {
        "darwin-aarch64": "c240d7f0ccb90c263a849fcdb09b7ee62630d921348ed6aafda86b9d577bc510",
        "darwin-x64": "50a3491f73abc2fe81673171a85762d3bc2cc1680ccecadd983de99adf77977e",
        "windows-aarch64": "2d57a0eec0cb44d95c918c3f9734f60455a1306ae5085d76fc68f44e3ee30d09",
        "windows-x64": "cd2c0fccc78f3ede1f50ca827a15f063eda13d4d150a3d0674f4f6e323d864a5",
        "linux-aarch64": "baa6bb36f51d6e58561e02bbea825038a9df454f673d6d776e8bbf86f8c7850e",
        "linux-x64": "bf8ccbfb2b0b80159e0f9a6d15c55317add8077534dbc6130a3edb52fccb395c",
    },
    "1.4.5": {
        "darwin-aarch64": "b5d6bc2e13caf14e57c89661e89efd073ff16165b41bfe43882616410609cd10",
        "darwin-x64": "a4972e778cce4b6a194d7d289f326aa61576d71d80b7a53e9da2f3739566e5fd",
        "windows-aarch64": "41f57d49c3c6811888d9633c569e40b4eb1f7e92b5e5336e3abd3af03187d77a",
        "windows-x64": "815ab45ec7f549abf87e6869584b506eab088e24225683957b7e150b47d6de30",
        "linux-aarch64": "18656a3bf0ea5641f5796ae4213b75255579a70a0fded2f337933785568cdf84",
        "linux-x64": "94559b3b528995a49452f9f2404cec74f2efd7d06e0a000a8cd214b02c3666eb",
    },
}

_BUN_REPOSITORY_BUILD = """\
package(default_visibility = ["//visibility:public"])

exports_files(["{binary}"])

filegroup(
    name = "bin",
    srcs = ["{binary}"],
)
"""

def _bun_archive_sha(version, platform):
    version_shas = _KNOWN_BUN_SHA256.get(version)
    if not version_shas:
        fail("Unsupported Bun version '{}'. Add pinned SHA-256 values to //bun:extensions.bzl.".format(version))
    sha256 = version_shas.get(platform)
    if not sha256:
        fail("Unsupported Bun platform '{}' for version '{}'.".format(platform, version))
    return sha256

def _bun_archive_url(version, platform):
    return _BUN_RELEASE_URL.format(version = version, platform = platform)

def _select_host_platform(repository_ctx):
    os_name = repository_ctx.os.name.lower()
    arch = repository_ctx.os.arch.lower()

    if "mac" in os_name or "darwin" in os_name:
        if arch in ["aarch64", "arm64"]:
            return "darwin-aarch64"
        if arch in ["amd64", "x86_64", "x64"]:
            return "darwin-x64"

    if "linux" in os_name:
        if arch in ["aarch64", "arm64"]:
            return "linux-aarch64"
        if arch in ["amd64", "x86_64", "x64"]:
            return "linux-x64"

    if "windows" in os_name:
        if arch in ["aarch64", "arm64"]:
            return "windows-aarch64"
        if arch in ["amd64", "x86_64", "x64"]:
            return "windows-x64"

    fail("Unsupported Bun host platform: os={}, arch={}".format(repository_ctx.os.name, repository_ctx.os.arch))

def _download_bun_repository(repository_ctx, platform):
    version = repository_ctx.attr.version
    repository_ctx.download_and_extract(
        url = _bun_archive_url(version, platform),
        sha256 = _bun_archive_sha(version, platform),
        stripPrefix = "bun-{}".format(platform),
    )
    binary = "bun.exe" if platform.startswith("windows-") else "bun"
    build = _BUN_REPOSITORY_BUILD.format(binary = binary)
    if binary == "bun.exe":
        build += '\nalias(name = "bun", actual = ":bun.exe")\n'
    repository_ctx.file("BUILD.bazel", build)

def _bun_host_repository_impl(repository_ctx):
    _download_bun_repository(repository_ctx, _select_host_platform(repository_ctx))

_bun_host_repository = repository_rule(
    implementation = _bun_host_repository_impl,
    attrs = {
        "version": attr.string(default = _DEFAULT_BUN_VERSION),
    },
)

def _bun_runtime_impl(ctx):
    _download_bun_repository(ctx, ctx.attr.platform)

_bun_runtime = repository_rule(
    implementation = _bun_runtime_impl,
    attrs = {"platform": attr.string(mandatory = True), "version": attr.string(mandatory = True)},
)

_toolchain = tag_class(
    attrs = {
        "version": attr.string(default = _DEFAULT_BUN_VERSION),
    },
)

def _bun_extension_impl(module_ctx):
    version = _DEFAULT_BUN_VERSION
    for mod in module_ctx.modules:
        for toolchain in mod.tags.toolchain:
            version = toolchain.version

    for name, platform, _, _ in BUN_PLATFORMS:
        maybe(_bun_runtime, name = "bun_" + name, platform = platform, version = version)
    maybe(
        _bun_host_repository,
        name = "bun_host",
        version = version,
    )

bun = module_extension(
    implementation = _bun_extension_impl,
    tag_classes = {"toolchain": _toolchain},
)
