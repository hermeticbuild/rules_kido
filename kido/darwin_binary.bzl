"""Executable wrapper for Darwin/arm64 programs."""

load("//kido/private:darwin_binary.bzl", _darwin_binary = "darwin_binary")
load("//kido/private:payload.bzl", "darwin_payload")

def darwin_binary(name, binary, target_platform = None, data = [], **kwargs):
    """Runs a Darwin/arm64 program via bazel run or as an executable tool.

    Args:
        name: Name of the wrapped executable.
        binary: A prebuilt Mach-O file or a source-built executable target.
        target_platform: Darwin/arm64 platform used to build the payload.
        data: Additional runtime files included with the payload's runfiles.
        **kwargs: Common Bazel rule attributes.
    """
    payload = name + ".__kido_payload"
    darwin_payload(
        name = payload,
        binary = binary,
        data = data,
        target_platform = target_platform,
        testonly = kwargs.get("testonly"),
        tags = ["manual"],
        visibility = ["//visibility:private"],
    )
    _darwin_binary(
        name = name,
        binary = binary,
        data = data,
        target_platform = target_platform,
        payload_manifest = payload,
        **kwargs
    )
