"""Downstream symbolic macro inheriting the public Darwin wrapper attributes."""

load("@rules_kido//kido:darwin_binary.bzl", "darwin_binary")

def _wrap_impl(name, visibility, **kwargs):
    darwin_binary(name = name, visibility = visibility, **kwargs)

inherited_darwin_binary = macro(
    inherit_attrs = darwin_binary,
    implementation = _wrap_impl,
)
