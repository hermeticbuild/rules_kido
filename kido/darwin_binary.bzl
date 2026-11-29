"""Executable wrapper for Darwin/arm64 programs."""

load("@hermetic_launcher//launcher:lib.bzl", "launcher")
load("//kido/private:payload.bzl", "PayloadPlatformInfo", "payload_transition")
load("//kido/private:toolchains.bzl", "WRAPPER_TYPE")

def _runfile_inputs(ctx, runfiles):
    inputs = {}
    for file in runfiles.files.to_list():
        path = launcher.to_rlocation_path(file)
        inputs[path] = path
    for link in runfiles.symlinks.to_list():
        path = ctx.workspace_name + "/" + link.path
        inputs[path] = path
    inputs.update({link.path: link.path for link in runfiles.root_symlinks.to_list()})
    inputs.update({ctx.workspace_name + "/" + name: "" for name in runfiles.empty_filenames.to_list()})
    return [{"dest": path, "src": inputs[path]} for path in sorted(inputs)]

def _darwin_binary_impl(ctx):
    if not ctx.attr._payload_platform[0][PayloadPlatformInfo].darwin_arm64:
        fail("target_platform must have the macOS and aarch64 constraints", attr = "target_platform")

    binary = ctx.attr.binary[0]
    info = binary[DefaultInfo]
    payload = ctx.executable.binary
    run_environment = binary[RunEnvironmentInfo] if RunEnvironmentInfo in binary else None
    payload_runfiles = ctx.runfiles(
        files = [payload] + ctx.files.data,
        transitive_files = info.files,
    ).merge_all(
        [info.default_runfiles, info.data_runfiles] +
        [target[DefaultInfo].default_runfiles for target in ctx.attr.data] +
        [target[DefaultInfo].data_runfiles for target in ctx.attr.data],
    )

    backend = ctx.toolchains[WRAPPER_TYPE].darwin
    output = ctx.actions.declare_file(ctx.label.name)
    if backend.backend == "native":
        launcher.entrypoint(payload).compile(ctx, output_file = output)
        runfiles = payload_runfiles
    else:
        config = ctx.actions.declare_file(output.basename + ".json", sibling = output)
        ctx.actions.write(config, json.encode({
            "cwd": ctx.workspace_name,
            "env": run_environment.environment if run_environment else {},
            "image": launcher.to_rlocation_path(backend.image),
            "image_ref": backend.image_ref,
            "inherit_env": run_environment.inherited_environment if run_environment else [],
            "inputs": _runfile_inputs(ctx, payload_runfiles),
            "kido": launcher.to_rlocation_path(backend.kido),
            "qemu": launcher.to_rlocation_path(backend.qemu.qemu_system),
            "qemu_data": launcher.to_rlocation_path(backend.qemu.system_data_anchor),
            "qemu_img": launcher.to_rlocation_path(backend.qemu.qemu_img),
            "runfiles": True,
            "tool": launcher.to_rlocation_path(payload),
        }))
        launcher.entrypoint(backend.launcher).runfiles(config).compile(ctx, output_file = output)
        runfiles = payload_runfiles.merge(ctx.runfiles(
            files = [config, backend.launcher],
            transitive_files = backend.files,
        ))

    providers = [DefaultInfo(executable = output, runfiles = runfiles)]
    if run_environment:
        providers.append(run_environment)
    return providers

darwin_binary = rule(
    implementation = _darwin_binary_impl,
    executable = True,
    attrs = {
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
        "_payload_platform": attr.label(default = "//kido/private:payload_platform", cfg = payload_transition),
        "_allowlist_function_transition": attr.label(
            default = "@bazel_tools//tools/allowlists/function_transition_allowlist",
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
