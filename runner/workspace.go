package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
)

type resolver func(string) (string, error)

// inputResolver resolves either paths relative to the action execroot or logical
// keys from the launcher's Bazel runfiles. A manifest can contain directory entries.
func inputResolver(runfiles bool) (resolver, error) {
	if !runfiles {
		return filepath.Abs, nil
	}
	dir := os.Getenv("RUNFILES_DIR")
	manifest := os.Getenv("RUNFILES_MANIFEST_FILE")
	if dir == "" && manifest == "" {
		return nil, errors.New("launcher's RUNFILES_DIR or RUNFILES_MANIFEST_FILE is required")
	}
	var entries map[string]string
	if manifest != "" {
		var err error
		entries, err = readManifest(manifest)
		if err != nil {
			return nil, err
		}
	}
	return func(key string) (string, error) {
		if !stagePath(key) {
			return "", fmt.Errorf("invalid runfiles key %q", key)
		}
		if dir != "" {
			candidate := filepath.Join(dir, key)
			if _, err := os.Stat(candidate); err == nil {
				return filepath.Abs(candidate)
			}
		}
		for prefix := key; prefix != "."; prefix = path.Dir(prefix) {
			if entry, ok := entries[prefix]; ok && entry != "" {
				return filepath.Abs(entry + strings.TrimPrefix(key, prefix))
			}
		}
		return "", fmt.Errorf("runfile %q: %w", key, os.ErrNotExist)
	}, nil
}

var manifestEscape = strings.NewReplacer(`\s`, " ", `\n`, "\n", `\b`, `\`)

func readManifest(filename string) (map[string]string, error) {
	f, err := os.Open(filename)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	entries := make(map[string]string)
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		line := scanner.Text()
		if line == "" {
			continue
		}
		escaped := strings.HasPrefix(line, " ")
		if escaped {
			line = line[1:]
		}
		key, src, found := strings.Cut(line, " ")
		if escaped {
			key, src = manifestEscape.Replace(key), manifestEscape.Replace(src)
		}
		if !found {
			src = key
		}
		if !stagePath(key) {
			return nil, fmt.Errorf("invalid runfiles key %q in %s", key, filename)
		}
		entries[key] = src
	}
	return entries, scanner.Err()
}

func stageWorkspace(ctx context.Context, stage *os.Root, resolve resolver, s spec) (map[string]string, error) {
	if s.PayloadRunfiles != nil {
		if err := stagePayloadRunfiles(ctx, stage, resolve, *s.PayloadRunfiles); err != nil {
			return nil, fmt.Errorf("staging payload runfiles: %w", err)
		}
	}
	for _, in := range s.Inputs {
		if err := addInput(ctx, stage, resolve, in); err != nil {
			return nil, fmt.Errorf("staging %q at %q: %w", in.Src, in.Dest, err)
		}
	}
	if info, err := stage.Stat(s.Tool); err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0o111 == 0 {
		return nil, fmt.Errorf("tool %q must be staged as an executable file", s.Tool)
	}
	if s.Cwd != "" {
		if err := stage.MkdirAll(s.Cwd, 0o755); err != nil {
			return nil, err
		}
	}
	for _, out := range s.Outputs {
		if err := stage.MkdirAll(path.Dir(out.Src), 0o755); err != nil {
			return nil, err
		}
	}
	env := s.Env
	if env == nil {
		env = make(map[string]string)
	}
	for _, key := range s.InheritEnv {
		if value, ok := os.LookupEnv(key); ok {
			env[key] = value
		}
	}
	if s.Runfiles {
		if _, err := stage.Lstat("_repo_mapping"); s.PayloadRunfiles == nil && errors.Is(err, os.ErrNotExist) {
			if mapping, err := resolve("_repo_mapping"); err == nil {
				if err := copyInput(ctx, mapping, stage, "_repo_mapping"); err != nil {
					return nil, err
				}
			}
		}
		env["RUNFILES_DIR"] = guestRoot
	}
	if s.ToolRunfilesDir != "" || s.ToolRunfilesManifest != "" {
		dir := s.Tool + ".runfiles"
		staged, err := stageToolRunfiles(ctx, stage, resolve, s, dir)
		if err != nil {
			return nil, fmt.Errorf("staging tool runfiles: %w", err)
		}
		if staged {
			env["RUNFILES_DIR"] = path.Join(guestRoot, dir)
		}
	}
	return env, nil
}

func stagePayloadRunfiles(ctx context.Context, stage *os.Root, resolve resolver, files payloadRunfiles) error {
	manifest, err := resolve(files.Manifest)
	if err != nil {
		return err
	}
	entries, err := readManifest(manifest)
	if err != nil {
		return err
	}
	for key, src := range entries {
		if key == files.Marker || key == "_repo_mapping" && files.RepoMapping != "" {
			continue
		}
		// The manifest's absolute host paths may refer to the build
		// machine. Resolve the same keys in the wrapper's actual runfiles.
		if src != "" {
			src = key
		}
		if err := addInput(ctx, stage, resolve, input{Src: src, Dest: key}); err != nil {
			return fmt.Errorf("staging runfile %q: %w", key, err)
		}
	}
	if files.RepoMapping != "" {
		return addInput(ctx, stage, resolve, input{Src: files.RepoMapping, Dest: "_repo_mapping"})
	}
	return nil
}

func stageToolRunfiles(ctx context.Context, stage *os.Root, resolve resolver, s spec, dest string) (bool, error) {
	if s.ToolRunfilesDir != "" {
		src, err := resolve(s.ToolRunfilesDir)
		if err == nil {
			src, err = filepath.EvalSymlinks(src)
		}
		if err == nil {
			return true, copyRunfiles(ctx, src, stage, dest)
		}
		if !errors.Is(err, os.ErrNotExist) {
			return false, err
		}
		if s.ToolRunfilesManifest == "" {
			// A FilesToRunProvider can hold a file with no runfiles.
			return false, nil
		}
	}
	manifest, err := resolve(s.ToolRunfilesManifest)
	if err != nil {
		return false, err
	}
	entries, err := readManifest(manifest)
	if err != nil {
		return false, err
	}
	if err := stage.MkdirAll(dest, 0o755); err != nil {
		return false, err
	}
	for key, src := range entries {
		if err := addInput(ctx, stage, filepath.Abs, input{Src: src, Dest: path.Join(dest, key)}); err != nil {
			return false, fmt.Errorf("staging tool runfile %q: %w", key, err)
		}
	}
	return true, nil
}

// A Bazel runfiles tree may contain absolute aliases to declared action inputs.
// Treat each alias as a top-level input, retaining the normal restrictions on
// symlinks within its target when it points to a directory artifact.
func copyRunfiles(ctx context.Context, src string, dst *os.Root, name string) error {
	return filepath.WalkDir(src, func(file string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		rel, err := filepath.Rel(src, file)
		if err != nil {
			return err
		}
		if rel == "MANIFEST" {
			return nil
		}
		target := path.Join(name, rel)
		if d.IsDir() {
			return dst.MkdirAll(target, 0o755)
		}
		return copyInput(ctx, file, dst, target)
	})
}

func addInput(ctx context.Context, stage *os.Root, resolve resolver, in input) error {
	if in.Src == "" {
		return copyFile(ctx, stage, in.Dest, 0o644, strings.NewReader(""))
	}
	src, err := resolve(in.Src)
	if err != nil {
		return err
	}
	return copyInput(ctx, src, stage, in.Dest)
}

// A top-level input may be a Bazel sandbox/runfiles symlink. Symlinks within
// declared directory inputs are copied as relative links confined to their tree.
func copyInput(ctx context.Context, src string, dst *os.Root, name string) error {
	info, err := os.Stat(src)
	if err != nil {
		return err
	}
	if info.IsDir() {
		root, err := os.OpenRoot(src)
		if err != nil {
			return err
		}
		defer root.Close()
		return copyTree(ctx, root.FS(), dst, name)
	}
	if !info.Mode().IsRegular() {
		return fmt.Errorf("unsupported input file type %v", info.Mode().Type())
	}
	file, err := os.Open(src)
	if err != nil {
		return err
	}
	defer file.Close()
	return copyFile(ctx, dst, name, info.Mode().Perm(), file)
}

func copyTree(ctx context.Context, src fs.FS, dst *os.Root, name string) error {
	return fs.WalkDir(src, ".", func(entry string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		target := path.Join(name, entry)
		switch {
		case d.IsDir():
			return dst.MkdirAll(target, 0o755)
		case d.Type()&fs.ModeSymlink != 0:
			link, err := fs.ReadLink(src, entry)
			if err != nil {
				return err
			}
			if filepath.IsAbs(link) || !filepath.IsLocal(path.Join(path.Dir(entry), link)) {
				return fmt.Errorf("symbolic link %q escapes its declared tree", entry)
			}
			// The source's os.Root also checks the resolved path through
			// other links, which can give .. a different meaning.
			if _, err := fs.Stat(src, entry); err != nil && !errors.Is(err, fs.ErrNotExist) {
				return fmt.Errorf("checking symbolic link %q in its declared tree: %w", entry, err)
			}
			return dst.Symlink(link, target)
		case d.Type().IsRegular():
			info, err := d.Info()
			if err != nil {
				return err
			}
			file, err := src.Open(entry)
			if err != nil {
				return err
			}
			defer file.Close()
			return copyFile(ctx, dst, target, info.Mode().Perm(), file)
		default:
			return fmt.Errorf("unsupported file type at %q: %v", entry, d.Type())
		}
	})
}

func copyFile(ctx context.Context, dst *os.Root, name string, mode fs.FileMode, src io.Reader) error {
	if err := dst.MkdirAll(path.Dir(name), 0o755); err != nil {
		return err
	}
	file, err := dst.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_EXCL, mode)
	if err != nil {
		return err
	}
	_, err = io.Copy(file, cancelReader{ctx, src})
	return errors.Join(err, file.Chmod(mode), file.Close())
}

type cancelReader struct {
	ctx context.Context
	src io.Reader
}

func (r cancelReader) Read(buf []byte) (int, error) {
	if err := r.ctx.Err(); err != nil {
		return 0, err
	}
	return r.src.Read(buf)
}

func exportOutputs(ctx context.Context, stage *os.Root, outputs []output) error {
	for _, out := range outputs {
		if err := copyOutput(ctx, stage, out); err != nil {
			return fmt.Errorf("collecting declared output %q: %w", out.Dest, err)
		}
	}
	return nil
}

func copyOutput(ctx context.Context, stage *os.Root, out output) error {
	info, err := stage.Lstat(out.Src)
	if err != nil {
		return err
	}
	if out.Directory && !info.IsDir() || !out.Directory && !info.Mode().IsRegular() {
		return fmt.Errorf("unexpected output file type %v", info.Mode().Type())
	}
	if out.Directory {
		return copyOutputTree(ctx, stage, out)
	}
	dir := filepath.Dir(out.Dest)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.MkdirTemp(dir, ".kido-output-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	dst, err := os.OpenRoot(tmp)
	if err != nil {
		return err
	}
	defer dst.Close()
	const artifact = "artifact"
	src, err := stage.Open(out.Src)
	if err != nil {
		return err
	}
	defer src.Close()
	if err := copyFile(ctx, dst, artifact, info.Mode().Perm(), src); err != nil {
		return err
	}
	return os.Rename(filepath.Join(tmp, artifact), out.Dest)
}

func copyOutputTree(ctx context.Context, stage *os.Root, out output) error {
	// Bazel may precreate a tree artifact root or mount it into the action's
	// sandbox. Populate that directory in place.
	if err := os.MkdirAll(out.Dest, 0o755); err != nil {
		return err
	}
	info, err := os.Lstat(out.Dest)
	if err != nil {
		return err
	}
	if !info.IsDir() {
		return fmt.Errorf("output destination %q must be a directory", out.Dest)
	}
	dst, err := os.OpenRoot(out.Dest)
	if err != nil {
		return err
	}
	defer dst.Close()
	src, err := stage.OpenRoot(out.Src)
	if err != nil {
		return err
	}
	defer src.Close()
	return copyTree(ctx, src.FS(), dst, ".")
}
