"""Stage the VM inputs from the consumer's ordinary QEMU toolchain."""

_QEMU_TOOLCHAIN = Label("@rules_qemu//qemu:target_toolchain_type")

def _legacy_x86_vm_inputs_impl(ctx):
    qemu = ctx.toolchains[_QEMU_TOOLCHAIN].qemu_system_info
    if qemu.system_target != "x86_64-softmmu" or qemu.machine != "pc" or qemu.accel != "tcg":
        fail("Expected the consumer's legacy x86_64-softmmu pc/TCG toolchain, got {} {}/{}".format(qemu.system_target, qemu.machine, qemu.accel))

    return [DefaultInfo(runfiles = ctx.runfiles(
        root_symlinks = {
            "legacy-x86/boot.img": ctx.file.boot,
            "legacy-x86/qemu": qemu.qemu_system,
            "legacy-x86/share": qemu.system_data_anchor,
        },
        transitive_files = qemu.system_data_files,
    ))]

legacy_x86_vm_inputs = rule(
    implementation = _legacy_x86_vm_inputs_impl,
    attrs = {"boot": attr.label(allow_single_file = True, mandatory = True)},
    toolchains = [_QEMU_TOOLCHAIN],
)
