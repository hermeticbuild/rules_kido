# External consumer tests

Run `bazel test //...` from this directory on Linux amd64, Linux arm64, or
Apple Silicon macOS. The module imports the adjacent `rules_kido` checkout
through Bzlmod.

- `source_test` uses hermetic-llvm to compile a Darwin arm64 C executable. It
  checks the guest OS and architecture, arguments, the executable's runfiles,
  additional wrapper runfiles, a nonzero exit status, and a generate action
  with declared inputs, environment, an output file, and a nested file in an
  output directory.
- `prebuilt_test` uses the upstream [esbuild 0.25.12 macOS arm64 npm package](https://www.npmjs.com/package/@esbuild/darwin-arm64/v/0.25.12).
  Bazel verifies the archive digest. Both the executable wrapper and the
  generate action run its `bin/esbuild` and produce the expected JavaScript.
- The Linux-only `legacy_x86_vm_test` resolves an ordinary QEMU system
  toolchain from the consumer's broad Linux registration. It checks the x86-64
  target through QMP and boots a freestanding BIOS sector that writes an
  execution marker. Linux lanes run it alongside both Darwin tests.
- The `cli_override` package supplies an amd64-only stand-in for a custom CLI.
  CI selects it with `--extra_toolchains=//cli_override:all` during analysis
  and checks the generator inputs and wrapper runfiles with different Linux
  execution and target architectures. The execution tests use the default CLI.

To run the full matrix on BuildBuddy, use a private Bazel rc containing your
BuildBuddy headers and any instance settings:

```sh
bazel --bazelrc=/path/to/private-buildbuddy.bazelrc test --config=rbe_amd64 //...
bazel --bazelrc=/path/to/private-buildbuddy.bazelrc test --config=rbe_arm64 //...
```

To check that a consumer's explicit guest setting coexists with Kido's Darwin
guest, repeat either Linux lane with
`--@rules_qemu//qemu:system_target=x86_64-softmmu`.

Each remote lane checks the test executor architecture and requires remote
execution. CI uses BuildBuddy for trusted Linux jobs and GitHub-hosted runners
for native macOS and untrusted pull requests.
