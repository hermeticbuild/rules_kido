"""Declare actions running Darwin/arm64 tools on a resolved execution group."""

load("//kido/private:toolchains.bzl", "RUNNER_TYPE")

def _resolve(ctx, *, exec_group = "default"):
    """Select the Darwin runner for the specified execution group.

    Args:
        ctx: Consuming rule context.
        exec_group: Group that declares darwin_actions.toolchain_type.

    Returns:
        The runner handle for darwin_actions.run and darwin_actions.add_path.
    """
    group = None if exec_group == "default" else exec_group
    toolchains = ctx.toolchains if group == None else ctx.exec_groups[group].toolchains
    return struct(darwin = toolchains[RUNNER_TYPE].darwin, exec_group = group)

# buildifier: disable=unused-variable
def _add_path(runner, args, file, format = "%s"):
    """Append an execroot-relative File argument with deferred path mapping.

    Args:
        runner: Handle returned by darwin_actions.resolve.
        args: Args object receiving the argument.
        file: File or tree artifact. Include it in inputs or outputs of run.
        format: Format string, such as --output=%s.
    """
    args.add_all([file], format_each = format, expand_directories = False)

def _action_config(config):
    backend = config.backend
    spec = {
        "env": config.env,
        "image": backend.image.path,
        "image_ref": backend.image_ref,
        "kido": backend.kido.path,
        "outputs": [
            {"src": file.path, "dest": file.path, "directory": file.is_directory}
            for file in config.outputs
        ],
        "qemu": backend.qemu.qemu_system.path,
        "qemu_data": backend.qemu.system_data_anchor.path,
        "qemu_img": backend.qemu.qemu_img.path,
        "tool": config.payload.path,
    }
    if config.is_provider:
        spec["tool_runfiles_dir"] = config.payload.path + ".runfiles"
    if config.manifest:
        spec["tool_runfiles_manifest"] = config.manifest.path
    return json.encode(spec)[:-1] + ', "inputs": ['

def _action_input(file):
    return json.encode({"src": file.path, "dest": file.path})

def _run(
        ctx,
        *,
        runner,
        executable,
        outputs,
        arguments = [],
        inputs = [],
        env = {},
        runtime_files = [],
        tools = [],
        mnemonic = "DarwinRun",
        progress_message = None,
        **kwargs):
    """Declare a Darwin/arm64 action in the runner's execution group.

    Linux stages the input Files in a temporary guest workspace and copies
    out the declared outputs. Use add_path for input and output arguments.
    macOS calls the executable directly.

    Args:
        ctx: Consuming rule context.
        runner: Handle returned by darwin_actions.resolve.
        executable: Darwin/arm64 File or FilesToRunProvider. Build source tools
            for Darwin/arm64 with a separate configuration transition.
        outputs: Declared output Files or tree artifacts.
        arguments: List of strings and Args objects for the Darwin process.
        inputs: List or depset of input Files.
        env: Environment variables explicitly passed to the Darwin process.
        runtime_files: Additional input Files required by the payload.
        tools: Additional Files or FilesToRunProviders, or a depset of Files.
            Files and tool executables are staged. The main executable's
            runfiles are staged automatically when supplied as a provider.
            List any additional tools' guest runtime files in runtime_files.
        mnemonic: Action mnemonic.
        progress_message: Optional progress message.
        **kwargs: Additional ctx.actions.run arguments, excluding exec_group
            and toolchain, which come from runner.
    """
    input_set = depset(runtime_files, transitive = [inputs if type(inputs) == "depset" else depset(inputs)])
    backend = runner.darwin
    if backend.backend == "native":
        ctx.actions.run(
            executable = executable,
            arguments = arguments,
            inputs = input_set,
            outputs = outputs,
            env = env,
            tools = tools,
            exec_group = runner.exec_group,
            toolchain = RUNNER_TYPE,
            mnemonic = mnemonic,
            progress_message = progress_message,
            **kwargs
        )
        return

    is_provider = type(executable) == "FilesToRunProvider"
    payload = executable.executable if is_provider else executable
    if payload == None:
        fail("darwin_actions.run requires an executable file")
    tools = [tools] if type(tools) == "depset" else tools
    staged_tools = [payload]
    input_sets = [input_set]
    for tool in tools:
        if type(tool) == "depset":
            input_sets.append(tool)
        else:
            file = tool.executable if type(tool) == "FilesToRunProvider" else tool
            if file != None:
                staged_tools.append(file)
    input_set = depset(staged_tools, transitive = input_sets)

    # Serialize the files under this action's path mapper. A separate write
    # action could choose a different output path mapping.
    config = ctx.actions.args()
    config.add_all([struct(
        backend = backend,
        env = env,
        is_provider = is_provider,
        manifest = executable.runfiles_manifest if is_provider else None,
        outputs = outputs,
        payload = payload,
    )], map_each = _action_config)

    # The param file stays a single JSON object. Whitespace between its lines
    # lets Args emit the input array without flattening its depset in analysis.
    config.add_joined(input_set, join_with = ",", map_each = _action_input, expand_directories = False)
    config.add("]}")
    config.set_param_file_format("multiline")
    config.use_param_file("%s", use_always = True)
    ctx.actions.run(
        executable = backend.launcher,
        arguments = [config] + arguments,
        inputs = depset(transitive = [input_set, backend.files]),
        outputs = outputs,
        tools = [executable] + tools,
        exec_group = runner.exec_group,
        toolchain = RUNNER_TYPE,
        mnemonic = mnemonic,
        progress_message = progress_message,
        **kwargs
    )

darwin_actions = struct(
    add_path = _add_path,
    resolve = _resolve,
    run = _run,
    toolchain_type = RUNNER_TYPE,
)
