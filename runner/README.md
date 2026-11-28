# Kido runtime assets

Run `python3 runner/build_runtime.py /tmp/kido-dist` from a checkout of this
repository. The script requires Python 3.12 or newer and a Go installation that
can select Go 1.26.3. It verifies the upstream Kido source archive by SHA-256,
then cross-compiles the Kido CLI and `kido-runner` for Linux amd64 and arm64.
It writes one tarball per architecture and a `SHA256SUMS` file into the output
directory. Each archive contains `kido`, `kido-runner`, license notices, and
source references. Bazel supplies QEMU and the guest image separately.

`kido-runner SPEC [ARG...]` takes the JSON launch configuration produced by
the Bazel rules. The config maps declared inputs into a private guest workspace
at `/work`. The tool and working directory are relative to that workspace.
The runner passes arguments verbatim and copies declared outputs to the host
after a successful exit. Action specs address host files relative to the
execroot. Launcher specs set `runfiles` and address them by logical Bazel
runfiles keys.
