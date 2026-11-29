# Releasing rules_kido

The Linux runtimes and the Bazel module have independent versions. For a
rules-only change, go straight to the module release and reuse the pinned runtime.

## Publish a Linux runtime

1. When upgrading upstream Kido, update its pin in [MODULE.bazel](../MODULE.bazel),
   the CLI version in [kido-build.patch](kido-build.patch), and any affected
   [license notices](runtime_metadata.bzl).
2. From the repository root, test and build both archives, then verify their checksums.

   ```sh
   bazel test //release:runtime_tests
   bazel build //release:runtime_release
   (cd bazel-bin/release && shasum -a 256 -c SHA256SUMS)
   ```

3. Set the new `runtime-vX.Y.Z` tag and both SHA-256 digests in
   [repositories.bzl](../kido/private/repositories.bzl). Run the
   [consumer tests](../e2e/consumer/README.md) on both BuildBuddy architectures.
   Before publishing, pass `--distdir=/absolute/path/to/bazel-bin/release` to
   those tests so Bazel can use the archives you just verified.
4. Tag the tested commit and attach both `kido-runtime-linux-*.tar.gz` files
   and `SHA256SUMS` to its GitHub release. Keep the module release marked as latest.

## Publish the Bazel module

1. Update the module version in [MODULE.bazel](../MODULE.bazel) and the
   [installation example](../README.md#install). Check that
   [CI](../.github/workflows/ci.yaml) passes for the release commit.
2. Tag that commit `vX.Y.Z`. Package its source as `rules_kido-vX.Y.Z.tar.gz`
   with the top-level directory `rules_kido-X.Y.Z/`.
3. Publish the source archive and its `SHA256SUMS` as the latest GitHub
   release. Include a copyable `archive_override` with the download URL,
   strip prefix, and integrity of the published archive in the release notes.
