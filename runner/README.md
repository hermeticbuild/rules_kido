# Kido runtime assets

Build from the standalone Bazel module in `release/`.

```sh
cd release
bazel test //:runtime_tests
bazel build //:runtime_release
```

Bazel fetches the pinned Go SDK and Kido source archive, applies the patches in
this directory, and cross-compiles the Kido CLI and `kido-runner` for Linux amd64
and arm64. The two `kido-runtime-linux-*.tar.gz` archives and `SHA256SUMS` are in
`release/bazel-bin/`. Each archive contains both executables, license notices,
source references, and the applied patches. Bazel supplies QEMU and the guest
image separately. The standalone module owns the release build dependencies.

When updating the Kido pin, update the CLI version in `release/kido-build.patch`
and refresh the license inventory in `release/runtime_metadata.bzl` alongside
the new upstream dependencies.

For workers that run builds as root or report overlay filesystem blocks,
`bazel test --config=runtime_regressions //:runtime_tests` runs the runner and
Kido patch regressions. CI runs the full package suites on a hosted Linux
runner.

Publish runtime archives under their own immutable `runtime-vX.Y.Z` tag. Update
the runtime tag and archive digests in `kido/private/repositories.bzl` before
creating the rules module's immutable `vX.Y.Z` source release.

Linux runs the Darwin guest with one vCPU and QEMU's instruction-counted clock.
Guest time can advance at a different rate from host wall time. Counting guest
instructions prevents host scheduling pauses from triggering Darwin kernel
spinlock timeouts during emulation.

Kido retries the read-only disk scan once if the guest helper reports a bus
error. Payload execution preserves its own exit status.

The runner allows the pinned Darwin 26.5 OCI image to load on workers that
report zero total filesystem blocks. Streaming writes still report actual disk
exhaustion, and Kido retains its free-space check for filesystems that report
their capacity.

Actions with declared outputs fail when Kido reports an incomplete copy-back.
This includes guest files that Kido excludes because they have multiple hard
links. Use independent files for outputs that share the same contents.

`kido-runner SPEC [ARG...]` takes the JSON launch configuration produced by
the Bazel rules. The config maps declared inputs into a private guest workspace
at `/work`. The tool and working directory are relative to that workspace.
The runner passes arguments verbatim and copies declared outputs to the host
after a successful exit. Action specs address host files relative to the
execroot. Launcher specs set `runfiles` and address them by logical Bazel
runfiles keys.
