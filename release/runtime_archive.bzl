"""Package cross-built Go binaries and their corresponding licenses."""

load("@bazel_lib//lib:run_binary.bzl", "run_binary")
load("@tar.bzl", "tar")

_COREUTILS_TYPE = "@bazel_lib//lib:coreutils_toolchain_type"

def _runtime_mtree_impl(ctx):
    members = {"kido": ctx.file.kido, "kido-runner": ctx.file.runner}
    for file in ctx.files.metadata:
        # External repository short paths start with ../<repository>/.
        members[file.short_path.split("/", 2)[2]] = file
    for file in ctx.files.patches:
        members["sources/" + file.basename] = file

    lines = ["#mtree"]
    for name in sorted(members):
        lines.append("{} uid=0 gid=0 time=0 type=file mode={} nlink=1 content={}".format(
            _mtree_path(name),
            "0755" if name in ["kido", "kido-runner"] else "0644",
            _mtree_path(members[name].path),
        ))
    out = ctx.actions.declare_file(ctx.label.name + ".mtree")
    ctx.actions.write(out, "\n".join(lines) + "\n")
    return [DefaultInfo(files = depset([out]))]

def _mtree_path(path):
    return path.replace("\\", "\\134").replace(" ", "\\040").replace("\t", "\\011").replace("\n", "\\012")

_runtime_mtree = rule(
    implementation = _runtime_mtree_impl,
    attrs = {
        "kido": attr.label(allow_single_file = True, mandatory = True),
        "metadata": attr.label(allow_files = True, mandatory = True),
        "patches": attr.label_list(allow_files = [".patch"], mandatory = True),
        "runner": attr.label(allow_single_file = True, mandatory = True),
    },
)

def _coreutils_binary_impl(ctx):
    binary = ctx.toolchains[_COREUTILS_TYPE].coreutils_info.bin
    out = ctx.actions.declare_file("coreutils")
    ctx.actions.symlink(output = out, target_file = binary, is_executable = True)
    return [DefaultInfo(executable = out, runfiles = ctx.runfiles(files = [binary]))]

_coreutils_binary = rule(
    implementation = _coreutils_binary_impl,
    executable = True,
    toolchains = [_COREUTILS_TYPE],
)

def runtime_release(name, *, kido_amd64, kido_arm64, metadata, patches, runner_amd64, runner_arm64):
    """Create the two runtime archives and their checksum manifest."""
    archives = []
    for arch, kido, runner in [("amd64", kido_amd64, runner_amd64), ("arm64", kido_arm64, runner_arm64)]:
        archive = "kido-runtime-linux-{}.tar.gz".format(arch)
        mtree_target = name + "_" + arch + "_mtree"
        _runtime_mtree(name = mtree_target, kido = kido, metadata = metadata, patches = patches, runner = runner)
        tar(
            name = name + "_" + arch,
            srcs = [kido, runner, metadata] + patches,
            args = ["--format=ustar"],
            compress = "gzip",
            compute_unused_inputs = 0,
            mtree = mtree_target,
            out = archive,
        )
        archives.append(archive)

    coreutils = name + "_coreutils"
    _coreutils_binary(name = coreutils)
    run_binary(
        name = name + "_checksums",
        srcs = archives,
        args = ["sha256sum"] + archives,
        chdir = "$(@D)",
        stdout = "SHA256SUMS",
        tool = coreutils,
    )
    native.filegroup(name = name, srcs = archives + ["SHA256SUMS"])
