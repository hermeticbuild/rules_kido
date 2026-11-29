"""Executable wrapper for Darwin/arm64 programs."""

load("//kido/private:darwin_binary.bzl", _darwin_binary = "darwin_binary")
load("//kido/private:payload.bzl", "darwin_payload")

def _darwin_binary_impl(name, visibility, binary, target_platform, data, **kwargs):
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
        visibility = visibility,
        **kwargs
    )

darwin_binary = macro(
    inherit_attrs = _darwin_binary,
    attrs = {"payload_manifest": None},
    implementation = _darwin_binary_impl,
    doc = "Runs a Darwin/arm64 program via bazel run or as an executable tool.",
)
