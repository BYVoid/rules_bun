"""Analysis regressions for Bun plugin build settings."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

def _plugin_settings_test_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, ctx.attr.message)
    return analysistest.end(env)

plugin_settings_test = analysistest.make(
    _plugin_settings_test_impl,
    attrs = {"message": attr.string(mandatory = True)},
    expect_failure = True,
)
