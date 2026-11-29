# kido-runner

On Linux, the Bazel rules invoke `kido-runner` to run a Darwin arm64 tool
inside Kido. The runner makes the tool's declared inputs available in the
guest, passes through its exit status, and returns declared outputs to Bazel
after a successful run.

Build and test the runner from the repository root.

```sh
bazel build //runner:kido_runner
bazel test //runner:runner_test
```
