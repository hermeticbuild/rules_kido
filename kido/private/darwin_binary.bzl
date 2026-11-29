"""Implementation of the executable wrapper for Darwin/arm64 programs."""

load("@hermetic_launcher//launcher:lib.bzl", "launcher")
load(":payload.bzl", "PayloadInfo", "manifest_transition", "payload_attrs")
load(":toolchains.bzl", "WRAPPER_TYPE")

def _darwin_binary_impl(ctx):
    metadata_target = ctx.attr.payload_manifest[0]
    payload = metadata_target[PayloadInfo]
    run_environment = metadata_target[RunEnvironmentInfo] if RunEnvironmentInfo in metadata_target else None
    runfiles = payload.runfiles
    backend = ctx.toolchains[WRAPPER_TYPE].darwin
    output = ctx.actions.declare_file(ctx.label.name)
    if backend.backend == "native":
        launcher.entrypoint(payload.executable).compile(ctx, output_file = output)
    else:
        metadata = metadata_target[DefaultInfo].files_to_run
        manifest = metadata.runfiles_manifest
        if manifest == None:
            fail("darwin_binary requires Bazel's runfiles manifest on Linux")
        mapping = metadata.repo_mapping_manifest
        config = ctx.actions.declare_file(output.basename + ".json", sibling = output)
        ctx.actions.write(config, json.encode({
            "cwd": ctx.workspace_name,
            "env": run_environment.environment if run_environment else {},
            "image": launcher.to_rlocation_path(backend.image),
            "image_ref": backend.image_ref,
            "inherit_env": run_environment.inherited_environment if run_environment else [],
            "kido": launcher.to_rlocation_path(backend.kido),
            "payload_runfiles": {
                "manifest": launcher.to_rlocation_path(manifest),
                "marker": launcher.to_rlocation_path(metadata.executable),
                "repo_mapping": launcher.to_rlocation_path(mapping) if mapping else "",
            },
            "qemu": launcher.to_rlocation_path(backend.qemu.qemu_system),
            "qemu_data": launcher.to_rlocation_path(backend.qemu.system_data_anchor),
            "qemu_img": launcher.to_rlocation_path(backend.qemu.qemu_img),
            "runfiles": True,
            "tool": launcher.to_rlocation_path(payload.executable),
        }))
        launcher.entrypoint(backend.launcher).runfiles(config).compile(ctx, output_file = output)
        runfiles = runfiles.merge(ctx.runfiles(
            files = [config, backend.launcher, manifest] + ([mapping] if mapping else []),
            transitive_files = backend.files,
        ))

    providers = [DefaultInfo(executable = output, runfiles = runfiles)]
    if run_environment:
        providers.append(run_environment)
    return providers

darwin_binary = rule(
    implementation = _darwin_binary_impl,
    executable = True,
    attrs = payload_attrs() | {
        "payload_manifest": attr.label(
            cfg = manifest_transition,
            mandatory = True,
            providers = [PayloadInfo],
        ),
    },
    toolchains = [WRAPPER_TYPE, launcher.finalizer_toolchain_type, launcher.template_toolchain_type],
    doc = """Runs a Darwin/arm64 payload via bazel run or as a Bazel executable tool.

The wrapper's target platform determines its runtime: native on macOS/arm64,
Kido on Linux/arm64 or Linux/x86_64. An executable dependency of another rule
should be configured with cfg = "exec" to target that action's executor.

Linux runs in a guest with the declared runfiles staged under RUNFILES_DIR.
Relative arguments resolve from the workspace's runfiles directory when using
bazel run. Source builds require a Darwin/arm64 compiler toolchain.
""",
)
