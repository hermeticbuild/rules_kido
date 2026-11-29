"""Expose the license notices and provenance for the pinned runtime sources."""

# Keep nested notices from the pinned dependencies, including xxhash in zstd.
_NOTICES = {
    "github.com/creack/pty": ["LICENSE"],
    "github.com/klauspost/compress": [
        "LICENSE",
        "gzhttp/LICENSE",
        "internal/lz4ref/LICENSE",
        "internal/snapref/LICENSE",
        "s2/LICENSE",
        "s2/cmd/internal/filepathx/LICENSE",
        "s2/cmd/internal/readahead/LICENSE",
        "snappy/LICENSE",
        "snappy/xerial/LICENSE",
        "zstd/internal/xxhash/LICENSE.txt",
    ],
    "go": [
        "LICENSE",
        "PATENTS",
        "src/vendor/golang.org/x/crypto/LICENSE",
        "src/vendor/golang.org/x/crypto/PATENTS",
        "src/vendor/golang.org/x/net/LICENSE",
        "src/vendor/golang.org/x/net/PATENTS",
        "src/vendor/golang.org/x/sys/LICENSE",
        "src/vendor/golang.org/x/sys/PATENTS",
        "src/vendor/golang.org/x/text/LICENSE",
        "src/vendor/golang.org/x/text/PATENTS",
    ],
    "golang.org/x/sys": ["LICENSE", "PATENTS"],
    "golang.org/x/term": ["LICENSE", "PATENTS"],
    "kido": ["LICENSE", "go.mod", "go.sum"],
    "rules_kido": ["LICENSE"],
}

def _runtime_metadata_impl(rctx):
    for anchor, component in rctx.attr.roots.items():
        root = rctx.path(anchor).dirname
        if anchor.package:
            for _ in anchor.package.split("/"):
                root = root.dirname
        for name in _NOTICES[component]:
            source = root.get_child(name)
            if not source.exists:
                fail("Missing notice {} from {}".format(name, component))
            rctx.symlink(source, "licenses/{}/{}".format(component, name.removeprefix("src/")))

    for patch in rctx.attr.patches:
        source = rctx.path(patch)
        rctx.symlink(source, "sources/" + source.basename)

    rctx.file("SOURCE.txt", """\
rules_kido runner and Bazel release sources are in the source archive for this release.
Kido {kido_version} source: {kido_url}
Kido source SHA-256: {kido_sha256}
Kido source changes and the Bazel build overlay are in sources/*.patch.
Go source: https://go.dev/dl/go{go_version}.src.tar.gz
Kido module versions and checksums are in licenses/kido/go.mod and go.sum.
""".format(
        go_version = rctx.attr.go_version,
        kido_version = rctx.attr.kido_version,
        kido_url = rctx.attr.kido_url,
        kido_sha256 = rctx.attr.kido_sha256,
    ))
    rctx.file("BUILD.bazel", """\
filegroup(
    name = "files",
    srcs = ["SOURCE.txt"] + glob(["licenses/**", "sources/**"]),
    visibility = ["//visibility:public"],
)
""")
    return rctx.repo_metadata(reproducible = True)

runtime_metadata = repository_rule(
    implementation = _runtime_metadata_impl,
    attrs = {
        "go_version": attr.string(mandatory = True),
        "kido_sha256": attr.string(mandatory = True),
        "kido_url": attr.string(mandatory = True),
        "kido_version": attr.string(mandatory = True),
        "patches": attr.label_list(allow_files = [".patch"], mandatory = True),
        "roots": attr.label_keyed_string_dict(mandatory = True),
    },
)
