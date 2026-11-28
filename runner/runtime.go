package main

import (
	"archive/tar"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
)

func stageQEMU(ctx context.Context, scratch string, resolve resolver, s spec) (string, error) {
	qemu, err := resolve(s.QEMU)
	if err != nil {
		return "", err
	}
	img, err := resolve(s.QEMUImg)
	if err != nil {
		return "", err
	}
	root, err := os.OpenRoot(scratch)
	if err != nil {
		return "", err
	}
	defer root.Close()
	// Kido uses qemu-img next to the emulator. QEMU resolves its executable
	// path to locate share/qemu, so copy the binary into the private layout.
	const emulator = "bin/qemu-system-aarch64"
	if err := copyInput(ctx, qemu, root, emulator); err != nil {
		return "", err
	}
	if err := os.Symlink(img, filepath.Join(scratch, "bin/qemu-img")); err != nil {
		return "", err
	}
	if s.QEMUData != "" {
		data, err := resolve(s.QEMUData)
		if err != nil {
			return "", err
		}
		if err := os.Symlink(data, filepath.Join(scratch, "share/qemu")); err != nil {
			return "", err
		}
	}
	return filepath.Join(scratch, emulator), nil
}

// Kido usually stops QEMU itself. QEMU is in its own session, so killing the
// Kido process group after a cancellation timeout may leave a VM alive. The
// copied emulator's private path identifies this invocation's process.
func stopDetachedQEMU(scratch, qemu string) {
	files, _ := filepath.Glob(filepath.Join(scratch, "k/containers/*/qemu.pid"))
	for _, filename := range files {
		data, err := os.ReadFile(filename)
		if err != nil {
			continue
		}
		pid, err := strconv.Atoi(strings.TrimSpace(string(data)))
		if err != nil || pid <= 0 {
			continue
		}
		exe, err := os.Readlink(filepath.Join("/proc", strconv.Itoa(pid), "exe"))
		if err == nil && exe == qemu {
			_ = syscall.Kill(pid, syscall.SIGKILL)
		}
	}
}

type descriptor struct {
	Digest string `json:"digest"`
}

func (d descriptor) filename() (string, error) {
	encoded, ok := strings.CutPrefix(d.Digest, "sha256:")
	if !ok || len(encoded) != 64 {
		return "", fmt.Errorf("invalid OCI blob digest %q", d.Digest)
	}
	if _, err := hex.DecodeString(encoded); err != nil {
		return "", fmt.Errorf("invalid OCI blob digest %q", d.Digest)
	}
	return path.Join("blobs/sha256", encoded), nil
}

// Kido can load an OCI layout tar. Build the tar from the index and the exact
// declared files it references, including in manifest-only runfiles mode.
func imageArchive(ctx context.Context, scratch, image string, resolve resolver) (string, error) {
	filename, err := resolve(image)
	if err != nil {
		return "", err
	}
	if path.Base(image) != "index.json" {
		return filename, nil
	}
	var index struct {
		Manifests []descriptor `json:"manifests"`
	}
	if err := readJSON(filename, &index); err != nil {
		return "", err
	}
	if len(index.Manifests) == 0 {
		return "", errors.New("guest OCI index declares no manifests")
	}

	resolveLayout := func(name string) (string, error) { return resolve(path.Join(path.Dir(image), name)) }
	names := []string{"oci-layout", "index.json"}
	for _, desc := range index.Manifests {
		name, err := desc.filename()
		if err != nil {
			return "", err
		}
		names = append(names, name)
		manifestPath, err := resolveLayout(name)
		if err != nil {
			return "", err
		}
		var manifest struct {
			Config descriptor   `json:"config"`
			Layers []descriptor `json:"layers"`
		}
		if err := readJSON(manifestPath, &manifest); err != nil {
			return "", err
		}
		for _, blob := range append(manifest.Layers, manifest.Config) {
			name, err := blob.filename()
			if err != nil {
				return "", err
			}
			names = append(names, name)
		}
	}

	archive := filepath.Join(scratch, "image.tar")
	f, err := os.Create(archive)
	if err != nil {
		return "", err
	}
	defer f.Close()
	tw := tar.NewWriter(f)
	added := make(map[string]bool)
	for _, name := range names {
		if added[name] {
			continue
		}
		added[name] = true
		file, err := resolveLayout(name)
		if err != nil {
			return "", err
		}
		if err := addArchiveFile(ctx, tw, name, file); err != nil {
			return "", err
		}
	}
	return archive, errors.Join(tw.Close(), f.Close())
}

func readJSON(filename string, value any) error {
	file, err := os.Open(filename)
	if err != nil {
		return err
	}
	defer file.Close()
	if err := json.NewDecoder(file).Decode(value); err != nil {
		return fmt.Errorf("reading %s: %w", filename, err)
	}
	return nil
}

func addArchiveFile(ctx context.Context, tw *tar.Writer, name, filename string) error {
	f, err := os.Open(filename)
	if err != nil {
		return err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return fmt.Errorf("OCI layout member %q must be a regular file", name)
	}
	if err := tw.WriteHeader(&tar.Header{Name: name, Mode: 0o644, Size: info.Size()}); err != nil {
		return err
	}
	_, err = io.Copy(tw, cancelReader{ctx, f})
	return err
}
