"""Build wrapper payloads in a Darwin/arm64 configuration."""

_PLATFORMS = "//command_line_option:platforms"

def _payload_transition(_settings, attr):
    return {_PLATFORMS: [str(attr.target_platform)]}

payload_transition = transition(
    implementation = _payload_transition,
    inputs = [],
    outputs = [_PLATFORMS],
)

PayloadPlatformInfo = provider(doc = "Platform constraints of a wrapper payload.", fields = ["darwin_arm64"])

def _platform_impl(ctx):
    return [PayloadPlatformInfo(
        darwin_arm64 = (
            ctx.target_platform_has_constraint(ctx.attr._darwin[platform_common.ConstraintValueInfo]) and
            ctx.target_platform_has_constraint(ctx.attr._arm64[platform_common.ConstraintValueInfo])
        ),
    )]

payload_platform = rule(
    implementation = _platform_impl,
    attrs = {
        "_darwin": attr.label(default = "@platforms//os:osx"),
        "_arm64": attr.label(default = "@platforms//cpu:aarch64"),
    },
)
