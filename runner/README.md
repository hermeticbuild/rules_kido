# Kido runtime assets

Run `python3 runner/build_runtime.py /tmp/kido-dist` from a checkout of this
repository. The script requires Git, Python 3.12 or newer, and a Go installation
that can select Go 1.26.3. It verifies the upstream Kido source archive by
SHA-256, applies the patches in this directory, then cross-compiles the Kido CLI
and `kido-runner` for Linux amd64 and arm64.
It writes one tarball per architecture and a `SHA256SUMS` file into the output
directory. Each archive contains `kido`, `kido-runner`, license notices, and
source references. Bazel supplies QEMU and the guest image separately.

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
