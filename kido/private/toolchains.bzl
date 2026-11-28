"""Darwin execution backends and their QEMU dependencies."""

load("@rules_qemu//qemu:qemu_system_toolchain.bzl", "QemuSystemToolchainInfo", "qemu_system_toolchain")
load(":repositories.bzl", "GUEST_IMAGE")

RUNNER_TYPE = Label("//kido:runner_toolchain_type")
WRAPPER_TYPE = Label("//kido:wrapper_toolchain_type")

def _native_impl(_ctx):
    return [platform_common.ToolchainInfo(darwin = struct(backend = "native"))]

_native = rule(implementation = _native_impl)

def _linux_impl(ctx):
    qemu = ctx.attr.qemu[QemuSystemToolchainInfo]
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
        "qemu": attr.label(providers = [QemuSystemToolchainInfo], mandatory = True),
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

    for arch, cpu in [("amd64", "x86_64"), ("arm64", "aarch64")]:
        name = "linux_" + arch
        qemu_data = "@qemu_system_data_prebuilt_linux_{}//:qemu-system-data".format(arch)

        # Select these artifacts by the Kido backend's host architecture.
        # Global QEMU registrations can select a different system target.
        qemu_system_toolchain(
            name = name + "_qemu",
            machine = "virt",
            qemu_img = "@qemu_img_prebuilt_linux_{}//:qemu-img".format(arch),
            qemu_system = "@qemu_system_bin_prebuilt_linux_{}_aarch64_softmmu//:qemu-system-aarch64".format(arch),
            system_data = qemu_data,
            system_data_anchor = qemu_data,
            system_target = "aarch64-softmmu",
            tags = ["manual"],
            target_arch = "aarch64",
        )
        _linux(
            name = name,
            qemu = name + "_qemu",
            kido = "@kido_runtime_linux_{}//:kido".format(arch),
            launcher = "@kido_runtime_linux_{}//:kido-runner".format(arch),
            image = "@kido_guest//:index.json",
            image_files = "@kido_guest//:image",
            tags = ["manual"],
        )
        _register(name, ["@platforms//os:linux", "@platforms//cpu:" + cpu])
