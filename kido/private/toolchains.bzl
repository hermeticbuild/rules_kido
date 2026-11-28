"""Darwin execution backends and isolated QEMU toolchain resolution."""

load(":repositories.bzl", "GUEST_IMAGE")

RUNNER_TYPE = Label("//kido:runner_toolchain_type")
WRAPPER_TYPE = Label("//kido:wrapper_toolchain_type")

_QEMU_TYPE = Label("@rules_qemu//qemu:target_toolchain_type")
_PLATFORMS = "//command_line_option:platforms"

def _select_qemu_platform(_settings, attr):
    return {_PLATFORMS: [str(attr.qemu_platform)]}

_qemu_transition = transition(
    implementation = _select_qemu_platform,
    inputs = [],
    outputs = [_PLATFORMS],
)

_QemuInfo = provider(doc = "QEMU system-mode files for a Kido Linux runtime.", fields = ["system"])

def _qemu_impl(ctx):
    system = ctx.toolchains[_QEMU_TYPE].qemu_system_info
    if system.system_target != "aarch64-softmmu":
        fail("rules_kido requires aarch64-softmmu, got " + system.system_target)
    return [_QemuInfo(system = system)]

# This rule only reads a provider. Select the QEMU artifact by its future
# runtime platform while allowing analysis and wrapper creation on macOS.
_qemu = rule(
    implementation = _qemu_impl,
    toolchains = [_QEMU_TYPE],
)

def _native_impl(_ctx):
    return [platform_common.ToolchainInfo(darwin = struct(backend = "native"))]

_native = rule(implementation = _native_impl)

def _linux_impl(ctx):
    qemu = ctx.attr.qemu[0][_QemuInfo].system
    files = depset(
        [ctx.file.kido, ctx.file.image, qemu.qemu_system, qemu.qemu_img, qemu.system_data_anchor],
        transitive = [depset(ctx.files.image_files), qemu.system_data_files],
    )
    return [platform_common.ToolchainInfo(darwin = struct(
        backend = "kido",
        files = files,
        launcher = ctx.file.launcher,
        kido = ctx.file.kido,
        qemu = qemu.qemu_system,
        qemu_img = qemu.qemu_img,
        qemu_data = qemu.system_data_anchor,
        image = ctx.file.image,
        image_ref = GUEST_IMAGE,
    ))]

_linux = rule(
    implementation = _linux_impl,
    attrs = {
        "image": attr.label(allow_single_file = True, mandatory = True),
        "image_files": attr.label(allow_files = True, mandatory = True),
        "kido": attr.label(allow_single_file = True, mandatory = True),
        "launcher": attr.label(allow_single_file = True, mandatory = True),
        "qemu": attr.label(cfg = _qemu_transition, providers = [_QemuInfo], mandatory = True),
        "qemu_platform": attr.label(providers = [platform_common.PlatformInfo], mandatory = True),
        "_allowlist_function_transition": attr.label(
            default = "@bazel_tools//tools/allowlists/function_transition_allowlist",
        ),
    },
)

def _register(name, constraints):
    native.toolchain(
        name = name + "_runner",
        toolchain = name,
        toolchain_type = RUNNER_TYPE,
        exec_compatible_with = constraints,
    )
    native.toolchain(
        name = name + "_wrapper",
        toolchain = name,
        toolchain_type = WRAPPER_TYPE,
        target_compatible_with = constraints,
    )

# buildifier: disable=unnamed-macro
def declare_toolchains():
    """Declares QEMU-backed Linux and native Darwin toolchains."""
    _native(name = "darwin_arm64")
    _register("darwin_arm64", ["@platforms//os:osx", "@platforms//cpu:aarch64"])

    _qemu(
        name = "qemu",
        target_compatible_with = ["kido_qemu"],
    )
    for arch, cpu in [("amd64", "x86_64"), ("arm64", "aarch64")]:
        name = "linux_" + arch
        _linux(
            name = name,
            qemu = "qemu",
            qemu_platform = "qemu_" + name,
            kido = "@kido_runtime_linux_{}//:kido".format(arch),
            launcher = "@kido_runtime_linux_{}//:kido-runner".format(arch),
            image = "@kido_guest//:index.json",
            image_files = "@kido_guest//:image",
            tags = ["manual"],
        )
        _register(name, ["@platforms//os:linux", "@platforms//cpu:" + cpu])
