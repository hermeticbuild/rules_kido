package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"os"
	"os/exec"
	"os/signal"
	"path"
	"path/filepath"
	"slices"
	"strings"
	"syscall"
	"time"
)

const (
	guestRoot      = "/work"
	pinnedGuestRef = "ghcr.io/kido-sh/darwin:26.5"
)

type input struct {
	Src  string `json:"src"`
	Dest string `json:"dest"`
}

type output struct {
	Src       string `json:"src"`
	Dest      string `json:"dest"`
	Directory bool   `json:"directory"`
}

type payloadRunfiles struct {
	Manifest    string `json:"manifest"`
	Marker      string `json:"marker"`
	RepoMapping string `json:"repo_mapping"`
}

type spec struct {
	Tool                 string            `json:"tool"`
	Cwd                  string            `json:"cwd"`
	Args                 []string          `json:"args"`
	Env                  map[string]string `json:"env"`
	InheritEnv           []string          `json:"inherit_env"`
	Inputs               []input           `json:"inputs"`
	Outputs              []output          `json:"outputs"`
	ToolRunfilesDir      string            `json:"tool_runfiles_dir"`
	ToolRunfilesManifest string            `json:"tool_runfiles_manifest"`
	Runfiles             bool              `json:"runfiles"`
	PayloadRunfiles      *payloadRunfiles  `json:"payload_runfiles"`
	Kido                 string            `json:"kido"`
	QEMU                 string            `json:"qemu"`
	QEMUImg              string            `json:"qemu_img"`
	QEMUData             string            `json:"qemu_data"`
	Image                string            `json:"image"`
	ImageRef             string            `json:"image_ref"`
}

type interrupted struct{ signal syscall.Signal }

func (e interrupted) Error() string { return e.signal.String() }

func main() {
	ctx, cancel := context.WithCancelCause(context.Background())
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	go func() { cancel(interrupted{(<-signals).(syscall.Signal)}) }()
	status, err := run(ctx, os.Args[1:])
	if err != nil {
		fmt.Fprintln(os.Stderr, "kido-runner:", err)
	}
	var sig interrupted
	if errors.As(context.Cause(ctx), &sig) {
		status = 128 + int(sig.signal)
	}
	signal.Stop(signals)
	os.Exit(status)
}

func run(ctx context.Context, args []string) (int, error) {
	if len(args) == 0 {
		return 125, errors.New("usage: kido-runner SPEC [ARG...]")
	}
	data, err := os.ReadFile(args[0])
	if err != nil {
		return 125, err
	}
	var s spec
	if err := json.Unmarshal(data, &s); err != nil {
		return 125, fmt.Errorf("reading spec: %w", err)
	}
	if err := validate(s); err != nil {
		return 125, err
	}
	resolve, err := inputResolver(s.Runfiles)
	if err != nil {
		return 125, err
	}

	// QEMU and Kido use Unix sockets under KIDO_HOME. Bazel's temporary and
	// output directories may be arbitrarily long.
	scratch, err := os.MkdirTemp("/tmp", "kido-")
	if err != nil {
		return 125, err
	}
	defer os.RemoveAll(scratch)
	work := filepath.Join(scratch, "work")
	for _, dir := range []string{work, filepath.Join(scratch, "bin"), filepath.Join(scratch, "share"), filepath.Join(scratch, "tmp")} {
		if err := os.Mkdir(dir, 0o755); err != nil {
			return 125, err
		}
	}
	stage, err := os.OpenRoot(work)
	if err != nil {
		return 125, err
	}
	defer stage.Close()

	env, err := stageWorkspace(ctx, stage, resolve, s)
	if err != nil {
		return 125, err
	}
	kido, err := resolve(s.Kido)
	if err != nil {
		return 125, err
	}
	qemu, err := stageQEMU(ctx, scratch, resolve, s)
	if err != nil {
		return 125, err
	}
	defer stopDetachedQEMU(scratch, qemu)
	archive, err := imageArchive(ctx, scratch, s.Image, resolve)
	if err != nil {
		return 125, err
	}

	hostEnv := []string{
		"HOME=" + scratch,
		"TMPDIR=" + filepath.Join(scratch, "tmp"),
		"PATH=/usr/bin:/bin",
		"KIDO_HOME=" + filepath.Join(scratch, "k"),
		"KIDO_BACKEND=qemu",
		"KIDO_ACCEL=tcg",
		"KIDO_QEMU=" + qemu,
	}
	if len(s.Outputs) != 0 {
		hostEnv = append(hostEnv, "KIDO_REQUIRE_COPY_BACK=1")
	}
	loadEnv := hostEnv
	if s.ImageRef == pinnedGuestRef && path.Base(s.Image) == "index.json" {
		loadEnv = append(loadEnv, "KIDO_ALLOW_UNREPORTED_IMPORT_CAPACITY=1")
	}
	if status, err := execute(ctx, loadEnv, false, kido, "load", "-q", "-i", archive); err != nil || status != 0 {
		return 125, fmt.Errorf("loading guest image (exit %d): %w", status, errOrExit(err))
	}

	cmd := []string{
		"run", "--rm", "--pull", "never", "--network", "none",
		"--cpus", "1", "--copy-mounts", "--entrypoint=", "--interactive",
		"--workdir", path.Join(guestRoot, s.Cwd), "-v", work + ":" + guestRoot,
	}
	for _, key := range slices.Sorted(maps.Keys(env)) {
		cmd = append(cmd, "--env", key+"="+env[key])
	}
	cmd = append(cmd, s.ImageRef, path.Join(guestRoot, s.Tool))
	cmd = append(cmd, s.Args...)
	cmd = append(cmd, args[1:]...)
	status, err := execute(ctx, hostEnv, true, kido, cmd...)
	if err != nil || status != 0 {
		return status, err
	}
	if err := exportOutputs(ctx, stage, s.Outputs); err != nil {
		return 125, err
	}
	return 0, nil
}

func validate(s spec) error {
	if !stagePath(s.Tool) {
		return fmt.Errorf("invalid staged tool path %q", s.Tool)
	}
	if s.Cwd != "" && s.Cwd != "." && !stagePath(s.Cwd) {
		return fmt.Errorf("invalid staged working directory %q", s.Cwd)
	}
	if s.Kido == "" || s.QEMU == "" || s.QEMUImg == "" || s.Image == "" || s.ImageRef == "" || strings.HasPrefix(s.ImageRef, "-") {
		return errors.New("spec requires kido, qemu, qemu_img, image and image_ref")
	}
	if s.PayloadRunfiles != nil && (!s.Runfiles || s.PayloadRunfiles.Manifest == "") {
		return errors.New("payload runfiles require runfiles mode and a manifest")
	}
	for _, in := range s.Inputs {
		if !stagePath(in.Dest) {
			return fmt.Errorf("invalid staged input path %q", in.Dest)
		}
	}
	for _, out := range s.Outputs {
		if !stagePath(out.Src) || out.Dest == "" {
			return fmt.Errorf("invalid output mapping %q to %q", out.Src, out.Dest)
		}
	}
	for key, value := range s.Env {
		if key == "" || strings.ContainsAny(key, "=\x00") || strings.ContainsRune(value, 0) {
			return fmt.Errorf("invalid environment assignment for %q", key)
		}
	}
	for _, key := range s.InheritEnv {
		if !s.Runfiles || key == "" || strings.ContainsAny(key, "=\x00") {
			return fmt.Errorf("invalid runfiles environment key %q", key)
		}
	}
	return nil
}

func stagePath(p string) bool {
	return p != "." && filepath.IsLocal(p) && filepath.Clean(p) == p && !strings.ContainsRune(p, 0)
}

func execute(ctx context.Context, env []string, interactive bool, name string, args ...string) (int, error) {
	if err := ctx.Err(); err != nil {
		return 125, err
	}
	cmd := exec.Command(name, args...)
	cmd.Env = env
	cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
	if interactive {
		cmd.Stdin = os.Stdin
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := cmd.Start(); err != nil {
		return 125, err
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	select {
	case err := <-done:
		if err == nil {
			return 0, nil
		}
		var exit *exec.ExitError
		if errors.As(err, &exit) {
			status := exit.Sys().(syscall.WaitStatus)
			if status.Signaled() {
				return 128 + int(status.Signal()), nil
			}
			return status.ExitStatus(), nil
		}
		return 125, err
	case <-ctx.Done():
		sig := syscall.SIGTERM
		var reason interrupted
		if errors.As(context.Cause(ctx), &reason) {
			sig = reason.signal
		}
		_ = syscall.Kill(-cmd.Process.Pid, sig)
		timer := time.NewTimer(10 * time.Second)
		defer timer.Stop()
		select {
		case <-done:
		case <-timer.C:
			_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
			<-done
		}
		return 128 + int(sig), nil
	}
}

func errOrExit(err error) error {
	if err != nil {
		return err
	}
	return errors.New("kido load failed")
}
