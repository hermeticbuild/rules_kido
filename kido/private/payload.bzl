"""Build wrapper payloads and describe their Bazel runfiles."""

_PLATFORMS = "//command_line_option:platforms"

def _payload_transition(_settings, attr):
    return {_PLATFORMS: [str(attr.target_platform)]}

payload_transition = transition(
    implementation = _payload_transition,
    inputs = [],
    outputs = [_PLATFORMS],
)

_RUNFILE_MANIFESTS = "//command_line_option:build_runfile_manifests"

def _manifest_transition(_settings, _attr):
    return {_RUNFILE_MANIFESTS: True}

# The wrapper can run with Bazel's runfiles links but without its own manifest.
# Its private manifest stays an ordinary runfile in that configuration.
manifest_transition = transition(
    implementation = _manifest_transition,
    inputs = [],
    outputs = [_RUNFILE_MANIFESTS],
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

PayloadInfo = provider(
    doc = "Original Darwin executable and its runtime files.",
    fields = ["executable", "runfiles"],
)

def payload_attrs():
    """Common attributes of the wrapper and the payload manifest target."""
    return {
        "binary": attr.label(
            allow_files = True,
            cfg = payload_transition,
            executable = True,
            mandatory = True,
            doc = "A prebuilt Mach-O file or a source-built executable target.",
        ),
        "data": attr.label_list(
            allow_files = True,
            doc = "Additional runtime files included with the payload's runfiles.",
        ),
        "target_platform": attr.label(
            default = Label("//platforms:darwin_arm64"),
            providers = [platform_common.PlatformInfo],
            doc = "Darwin/arm64 platform used to build the payload.",
        ),
        "_allowlist_function_transition": attr.label(
            default = "@bazel_tools//tools/allowlists/function_transition_allowlist",
        ),
    }

def _payload_impl(ctx):
    if not ctx.attr._payload_platform[0][PayloadPlatformInfo].darwin_arm64:
        fail("target_platform must have the macOS and aarch64 constraints", attr = "target_platform")

    binary = ctx.attr.binary[0]
    info = binary[DefaultInfo]
    executable = ctx.executable.binary
    runfiles = ctx.runfiles(
        files = [executable] + ctx.files.data,
        transitive_files = info.files,
    ).merge_all(
        [info.default_runfiles, info.data_runfiles] +
        [target[DefaultInfo].default_runfiles for target in ctx.attr.data] +
        [target[DefaultInfo].data_runfiles for target in ctx.attr.data],
    )

    # Bazel generates the effective manifest and repository mapping for an
    # executable. This marker owns that metadata and is never run.
    marker = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.write(marker, "", is_executable = True)
    providers = [
        DefaultInfo(executable = marker, runfiles = runfiles),
        PayloadInfo(executable = executable, runfiles = runfiles),
    ]
    if RunEnvironmentInfo in binary:
        providers.append(binary[RunEnvironmentInfo])
    return providers

darwin_payload = rule(
    implementation = _payload_impl,
    executable = True,
    attrs = payload_attrs() | {
        "_payload_platform": attr.label(default = "//kido/private:payload_platform", cfg = payload_transition),
    },
)
