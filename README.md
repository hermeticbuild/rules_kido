# rules_kido

Bazel rules for running Darwin arm64 command-line tools on Linux and Apple
Silicon macOS. Run a tool with `bazel run` or use it in a Bazel action that
produces build outputs.

| Execution platform | Backend |
| --- | --- |
| Linux x86_64 | Kido and QEMU TCG |
| Linux arm64 | Kido and QEMU TCG |
| macOS arm64 | Native |

Bazel fetches a pinned Kido runtime, QEMU distribution, and Darwin guest for
Linux execution. Linux workers can use software emulation without `/dev/kvm`.
Kido selects QEMU's `aarch64-softmmu` guest for the Linux host architecture.
Other QEMU consumers select their system targets independently.
The Linux guest has one virtual CPU and an instruction-counted virtual clock.
It provides a subset of macOS user space, so Linux execution requires the
tool's libraries and services to be available in that guest.

## Install

Use Bazel 8.5 or later with Bzlmod. Add `bazel_dep(name = "rules_kido", version = "0.1.2")`
and the pinned `archive_override` from the [release](https://github.com/hermeticbuild/rules_kido/releases/tag/v0.1.2)
to your `MODULE.bazel`. The module registers its execution toolchains for you.
To query its public targets, use `@rules_kido//kido/...` and
`@rules_kido//platforms/...`. The [runner](runner/README.md) and
[release](release/README.md) packages use development dependencies available in
the ruleset checkout.

## Run an executable

```starlark
load("@rules_kido//kido:darwin_binary.bzl", "darwin_binary")

darwin_binary(
    name = "tool",
    binary = "@my_tool//:tool-darwin-arm64",
    data = ["input.txt"],
)
```

`bazel run //:tool -- input.txt` passes the argument to the tool. The prebuilt
file needs executable permissions. On Linux, the guest sees the staged
runfiles, and relative paths resolve from the main workspace's runfiles.
When using the wrapper as a tool dependency, use `cfg = "exec"` so its runtime
matches the execution platform.

You can also pass a source target such as a `cc_binary` to `binary`.
`darwin_binary` builds it for Darwin arm64. Register a Darwin arm64 compiler
toolchain in the consuming module. For example, add
`bazel_dep(name = "llvm", version = "0.8.27")` and
`register_toolchains("@llvm//toolchain:all")` to use
[hermetic-llvm](https://github.com/hermeticbuild/hermetic-llvm). Set
`target_platform` if your compiler requires additional platform constraints.

## Use a Darwin tool in an action

Declare the toolchain in the consumer rule and pass Files to
`darwin_actions.add_path` so paths can be resolved in the action's execution
environment. A source-built generator needs a separate transition to a
Darwin arm64 platform. For a prebuilt executable, pass the file directly.

```starlark
load("@rules_kido//kido:actions.bzl", "darwin_actions")

def _generate(ctx):
    runner = darwin_actions.resolve(ctx, exec_group = "darwin")
    result = ctx.actions.declare_file(ctx.label.name + ".txt")
    args = ctx.actions.args()
    darwin_actions.add_path(runner, args, ctx.file.src)
    darwin_actions.add_path(runner, args, result, format = "--output=%s")
    darwin_actions.run(
        ctx,
        runner = runner,
        executable = ctx.file.generator,
        arguments = [args],
        inputs = [ctx.file.src],
        outputs = [result],
    )
    return [DefaultInfo(files = depset([result]))]

darwin_generate = rule(
    implementation = _generate,
    attrs = {
        "generator": attr.label(allow_single_file = True, mandatory = True),
        "src": attr.label(allow_single_file = True, mandatory = True),
    },
    exec_groups = {
        "darwin": exec_group(toolchains = [darwin_actions.toolchain_type]),
    },
)
```

On Linux, actions stage their declared inputs in the guest, run without guest
networking, and copy declared outputs back to Bazel. Write each declared output
as an independent file because Kido skips hard-linked files during copy-back. See the
[external consumer tests](e2e/consumer) for source-built and prebuilt examples
on all three execution platforms.

## Override the Kido CLI on Linux

To use a custom Kido build, declare toolchains in a package such as
`//tools/kido`. Each label must produce a single standalone executable for
the specified Linux architecture. For example, to replace only the amd64 CLI,
add the following to `tools/kido/BUILD.bazel`.

```starlark
load("@rules_kido//kido:toolchains.bzl", "declare_toolchains")

declare_toolchains(kido_clis = {"amd64": "//tools:my_linux_amd64_kido"})
```

Register the package in your root `MODULE.bazel` so Bazel prefers these
toolchains over the defaults.

```starlark
register_toolchains("//tools/kido:all")
```

The keys are `amd64` and `arm64`. Omitted architectures keep the pinned CLI.
`darwin_actions` selects the CLI for the action's execution platform and
`darwin_binary` selects it for the wrapper's target platform. Both keep the
pinned runner, QEMU, and guest. Native macOS execution is unchanged.

## Licenses

The Bazel rules and launcher are under [Apache 2.0](LICENSE). The runtime uses
independently licensed components. See [Kido](https://github.com/kido-sh/kido),
[the Darwin guest licensing inventory](https://github.com/kido-sh/darwin/blob/main/LICENSING.md),
and [QEMU's license](https://www.qemu.org/docs/master/about/license.html).
