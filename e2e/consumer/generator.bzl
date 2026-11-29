"""Downstream generator using the Darwin action API in a named exec group."""

load("@rules_kido//kido:actions.bzl", "darwin_actions")

def _generator_impl(ctx):
    runner = darwin_actions.resolve(ctx, exec_group = "darwin")
    suffix = ".js" if ctx.attr.esbuild else ".txt"
    source = ctx.actions.declare_file(ctx.label.name + "/input file" + suffix)
    result = ctx.actions.declare_file(ctx.label.name + "/output file" + suffix)
    outputs = [result]
    ctx.actions.write(source, ctx.attr.input)

    args = ctx.actions.args()
    darwin_actions.add_path(runner, args, source)
    if ctx.attr.esbuild:
        args.add_all(["--bundle", "--format=esm", "--minify"])
        darwin_actions.add_path(runner, args, result, format = "--outfile=%s")
        env = {}
    else:
        darwin_actions.add_path(runner, args, result)
        args.add_all(["space value", "", "$literal"])
        tree = ctx.actions.declare_directory(ctx.label.name + "/output tree")
        args.add("--tree")
        darwin_actions.add_path(runner, args, tree)
        outputs.append(tree)
        env = {"RULES_KIDO_FIXTURE_VALUE": "declared action environment"}

    darwin_actions.run(
        ctx,
        runner = runner,
        executable = ctx.file.binary,
        arguments = [args],
        env = env,
        inputs = depset([source]),
        outputs = outputs,
        mnemonic = "DarwinGenerator",
    )
    return [DefaultInfo(files = depset(outputs))]

darwin_generator = rule(
    implementation = _generator_impl,
    attrs = {
        "binary": attr.label(allow_single_file = True, mandatory = True),
        "esbuild": attr.bool(),
        "input": attr.string(mandatory = True),
    },
    exec_groups = {
        "darwin": exec_group(toolchains = [darwin_actions.toolchain_type]),
    },
)

def _runfiles_aliases_impl(ctx):
    return [DefaultInfo(runfiles = ctx.runfiles(
        symlinks = {"nested aliases/wrapper input.txt": ctx.file.data},
        root_symlinks = {"root aliases/tree": ctx.file.tree},
    ))]

runfiles_aliases = rule(
    implementation = _runfiles_aliases_impl,
    attrs = {
        "data": attr.label(allow_single_file = True),
        "tree": attr.label(allow_single_file = True),
    },
)
