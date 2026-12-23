"""Darwin execution backends and their QEMU dependencies."""

load(":repositories.bzl", "GUEST_IMAGE")

RUNNER_TYPE = Label("//kido:runner_toolchain_type")
WRAPPER_TYPE = Label("//kido:wrapper_toolchain_type")

_QEMU_EXEC_TYPE = Label("@rules_qemu//qemu:exec_toolchain_type")
_QEMU_TARGET_TYPE = Label("@rules_qemu//qemu:target_toolchain_type")
_QEMU_SYSTEM_TARGET = str(Label("@rules_qemu//qemu:system_target"))
_DARWIN_GUEST = "aarch64-softmmu"
_LINUX_CPUS = {"amd64": "x86_64", "arm64": "aarch64"}

DarwinRunnerInfo = provider(
    doc = "The execution backend for a Darwin arm64 payload. Only backend is set for native execution.",
    fields = {
        "backend": "Either native or kido.",
        "files": "Depset of guest image, Kido CLI, and QEMU runtime files.",
        "image": "File marking the root of the guest OCI image.",
        "image_ref": "Reference of the pinned guest image.",
        "kido": "Kido CLI executable File.",
        "launcher": "Linux Kido runner executable File.",
        "qemu": "QemuSystemToolchainInfo for the Linux execution architecture.",
    },
)

def _native_impl(_ctx):
    return [platform_common.ToolchainInfo(darwin = DarwinRunnerInfo(backend = "native"))]

_native = rule(implementation = _native_impl)

def _qemu_transition_impl(_settings, _attr):
    return {_QEMU_SYSTEM_TARGET: _DARWIN_GUEST}

_qemu_transition = transition(
    implementation = _qemu_transition_impl,
    inputs = [],
    outputs = [_QEMU_SYSTEM_TARGET],
)

def _linux_impl(ctx, qemu_type):
    qemu = ctx.toolchains[qemu_type].qemu_system_info
    if qemu.system_target != _DARWIN_GUEST:
        fail((
            "Kido requires QEMU system target {}, got {}. " +
            "Check custom QEMU registrations. A platform's flags override the guest request. " +
            "For other QEMU consumers, set the system_target flag on the command line or in their transitions."
        ).format(_DARWIN_GUEST, qemu.system_target))
    files = depset(
        [ctx.file.kido, ctx.file.image, qemu.qemu_system, qemu.qemu_img, qemu.system_data_anchor],
        transitive = [ctx.attr.image_files[DefaultInfo].files, qemu.system_data_files],
    )
    return [platform_common.ToolchainInfo(darwin = DarwinRunnerInfo(
        backend = "kido",
        files = files,
        launcher = ctx.file.launcher,
        kido = ctx.file.kido,
        qemu = qemu,
        image = ctx.file.image,
        image_ref = GUEST_IMAGE,
    ))]

_LINUX_ATTRS = {
    "image": attr.label(allow_single_file = True, mandatory = True),
    "image_files": attr.label(allow_files = True, mandatory = True),
    "launcher": attr.label(allow_single_file = True, mandatory = True),
    "_allowlist_function_transition": attr.label(
        default = "@bazel_tools//tools/allowlists/function_transition_allowlist",
    ),
}

def _linux_runner_impl(ctx):
    return _linux_impl(ctx, _QEMU_EXEC_TYPE)

# The consuming action's toolchain dependency pins its execution platform.
_linux_runner = rule(
    implementation = _linux_runner_impl,
    attrs = _LINUX_ATTRS | {
        "kido": attr.label(allow_single_file = True, cfg = "exec", mandatory = True),
    },
    cfg = _qemu_transition,
    toolchains = [_QEMU_EXEC_TYPE],
)

def _linux_wrapper_impl(ctx):
    return _linux_impl(ctx, _QEMU_TARGET_TYPE)

# The wrapper launches QEMU on its target platform once built.
_linux_wrapper = rule(
    implementation = _linux_wrapper_impl,
    attrs = _LINUX_ATTRS | {
        "kido": attr.label(allow_single_file = True, mandatory = True),
    },
    cfg = _qemu_transition,
    toolchains = [_QEMU_TARGET_TYPE],
)

def _register(name, constraints, *, runner, wrapper):
    native.toolchain(
        name = name + "_runner",
        toolchain = runner,
        toolchain_type = RUNNER_TYPE,
        exec_compatible_with = constraints,
    )
    native.toolchain(
        name = name + "_wrapper",
        toolchain = wrapper,
        toolchain_type = WRAPPER_TYPE,
        target_compatible_with = constraints,
    )

# buildifier: disable=unnamed-macro
def declare_toolchains(*, kido_clis = {}):
    """Declares QEMU-backed Linux and native Darwin toolchains.

    Call once in a BUILD package and register that package's toolchains
    with register_toolchains("//path/to/package:all") in MODULE.bazel.

    Args:
        kido_clis: Optional map from Linux architecture ("amd64" or "arm64")
            to a label producing a single, standalone Kido CLI executable.
            Omitted architectures use the pinned CLI.
    """
    for arch in kido_clis:
        if arch not in _LINUX_CPUS:
            fail("Unknown Kido CLI architecture '{}', expected amd64 or arm64".format(arch))

    _native(name = "darwin_arm64")
    _register(
        "darwin_arm64",
        [Label("@platforms//os:osx"), Label("@platforms//cpu:aarch64")],
        runner = "darwin_arm64",
        wrapper = "darwin_arm64",
    )

    for arch, cpu in _LINUX_CPUS.items():
        name = "linux_" + arch

        # Resolve the pinned assets in rules_kido's repository mapping.
        runtime = "@kido_runtime_linux_{}//:".format(arch)
        attrs = dict(
            kido = kido_clis.get(arch, Label(runtime + "kido")),
            launcher = Label(runtime + "kido-runner"),
            image = Label("@kido_guest//:index.json"),
            image_files = Label("@kido_guest//:image"),
            tags = ["manual"],
        )
        runner = name + "_runner_impl"
        wrapper = name + "_wrapper_impl"
        _linux_runner(name = runner, **attrs)
        _linux_wrapper(name = wrapper, **attrs)
        _register(name, [Label("@platforms//os:linux"), Label("@platforms//cpu:" + cpu)], runner = runner, wrapper = wrapper)
