"""Pinned QEMU guest and Linux launcher distributions."""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")

GUEST_IMAGE = "ghcr.io/kido-sh/darwin:26.5"

_GUEST_REGISTRY = "https://ghcr.io/v2/kido-sh/darwin"
_GUEST_INDEX_SHA256 = "49c0f2690bb8f2cf17418601c62d32ded0bbd0340d04fd5378c28488d4cf0e2c"
_OCI_INDEX = "application/vnd.oci.image.index.v1+json"
_OCI_MANIFEST = "application/vnd.oci.image.manifest.v1+json"
_KIDO_ARTIFACT = "application/vnd.kido.image.v1"

_RUNTIME_TAG = "runtime-v0.1.0"
_RUNTIME_SHA256 = {
    "amd64": "dea61d4724b63b69ceba524014f71f7400cbea4a2b0d61791b0578d5acbb8543",
    "arm64": "67606d814adf8e2d6f4176256e90f37d59eebb4e275e9f576fb7027579d70755",
}

def _download(ctx, *, endpoint, output, sha256, token, accept = "application/octet-stream"):
    url = _GUEST_REGISTRY + endpoint
    ctx.download(
        url = url,
        output = output,
        sha256 = sha256,
        canonical_id = url,
        headers = {"Accept": accept},
        auth = {url: {
            "type": "pattern",
            "pattern": "Bearer <password>",
            "password": token,
        }},
    )

def _blob_path(descriptor):
    digest = descriptor["digest"]
    if not digest.startswith("sha256:"):
        fail("Expected an OCI SHA-256 descriptor, got " + digest)
    return "blobs/sha256/" + digest.removeprefix("sha256:")

def _guest_impl(ctx):
    ctx.download(
        url = "https://ghcr.io/token?service=ghcr.io&scope=repository:kido-sh/darwin:pull",
        output = "registry-token.json",
    )
    token = json.decode(ctx.read("registry-token.json"))["token"]
    ctx.delete("registry-token.json")

    _download(
        ctx,
        endpoint = "/manifests/sha256:" + _GUEST_INDEX_SHA256,
        output = "registry-index.json",
        sha256 = _GUEST_INDEX_SHA256,
        token = token,
        accept = _OCI_INDEX,
    )
    index = json.decode(ctx.read("registry-index.json"))
    ctx.delete("registry-index.json")
    manifests = [
        descriptor
        for descriptor in index["manifests"]
        if descriptor.get("platform") == {"architecture": "arm64", "os": "darwin"} and
           descriptor.get("artifactType") == _KIDO_ARTIFACT
    ]
    if len(manifests) != 1:
        fail("Expected one Darwin/arm64 Kido manifest in the pinned guest index")

    descriptor = manifests[0]
    manifest_file = _blob_path(descriptor)
    _download(
        ctx,
        endpoint = "/manifests/" + descriptor["digest"],
        output = manifest_file,
        sha256 = manifest_file.split("/")[-1],
        token = token,
        accept = _OCI_MANIFEST,
    )
    manifest = json.decode(ctx.read(manifest_file))
    for blob in [manifest["config"]] + manifest["layers"]:
        path = _blob_path(blob)
        _download(
            ctx,
            endpoint = "/blobs/" + blob["digest"],
            output = path,
            sha256 = path.split("/")[-1],
            token = token,
        )

    # Kido uses the containerd annotation to recover the registry reference
    # on offline import. The original manifest and content blobs stay intact.
    annotations = dict(descriptor.get("annotations", {}))
    annotations.update({
        "io.containerd.image.name": GUEST_IMAGE,
        "org.opencontainers.image.ref.name": "26.5",
    })
    descriptor["annotations"] = annotations
    index["manifests"] = [descriptor]
    ctx.file("index.json", json.encode(index))
    ctx.file("oci-layout", json.encode({"imageLayoutVersion": "1.0.0"}))
    ctx.file("BUILD.bazel", """
exports_files(["index.json"])

filegroup(
    name = "image",
    srcs = ["index.json", "oci-layout"] + glob(["blobs/sha256/*"]),
    visibility = ["//visibility:public"],
)
""")
    return ctx.repo_metadata(reproducible = True)

_guest_repository = repository_rule(implementation = _guest_impl)

def _runtime_dependencies(ctx):
    _guest_repository(name = "kido_guest")
    for arch, sha256 in _RUNTIME_SHA256.items():
        asset = "kido-runtime-linux-{}.tar.gz".format(arch)
        http_archive(
            name = "kido_runtime_linux_" + arch,
            urls = ["https://github.com/hermeticbuild/rules_kido/releases/download/" + _RUNTIME_TAG + "/" + asset],
            sha256 = sha256,
            canonical_id = _RUNTIME_TAG + "/" + asset,
            build_file_content = 'exports_files(["kido", "kido-runner"])\n',
        )
    return ctx.extension_metadata(
        root_module_direct_deps = ["kido_guest", "kido_runtime_linux_amd64", "kido_runtime_linux_arm64"],
        root_module_direct_dev_deps = [],
        reproducible = True,
    )

runtime = module_extension(
    implementation = _runtime_dependencies,
    doc = "Fetches the pinned Darwin guest and Linux runtimes for rules_kido.",
)
