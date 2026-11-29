package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

func TestStagePayloadRunfilesFromManifestOnly(t *testing.T) {
	host := t.TempDir()
	if err := os.MkdirAll(filepath.Join(host, "tree", "nested"), 0o755); err != nil {
		t.Fatal(err)
	}
	for name, contents := range map[string]string{
		"payload":            "executable",
		"leaf":               "aliased data",
		"tree/nested/result": "tree contents",
		"mapping":            ",dependency,dependency+\n",
		"vm":                 "host-only runtime",
		"payload_manifest": " _main/alias\\sdir/leaf /build-machine/leaf\n" +
			"_main/empty \n_main/payload /build-machine/payload\n" +
			"root/tree /build-machine/tree\n" +
			"_repo_mapping /build-machine/payload.repo_mapping\n" +
			"_main/marker /build-machine/unused-executable\n",
		"wrapper_manifest": fmt.Sprintf(
			" _main/alias\\sdir/leaf %[1]s/leaf\n_main/payload %[1]s/payload\n"+
				"root/tree %[1]s/tree\npayload_manifest %[1]s/payload_manifest\n"+
				"mapping %[1]s/mapping\nguest_vm %[1]s/vm\n",
			host,
		),
	} {
		if err := os.WriteFile(filepath.Join(host, name), []byte(contents), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("RUNFILES_DIR", "")
	t.Setenv("RUNFILES_MANIFEST_FILE", filepath.Join(host, "wrapper_manifest"))
	resolve, err := inputResolver(true)
	if err != nil {
		t.Fatal(err)
	}
	stage, err := os.OpenRoot(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer stage.Close()
	env, err := stageWorkspace(t.Context(), stage, resolve, spec{
		Runfiles: true,
		Tool:     "_main/payload",
		PayloadRunfiles: &payloadRunfiles{
			Manifest:    "payload_manifest",
			Marker:      "_main/marker",
			RepoMapping: "mapping",
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if env["RUNFILES_DIR"] != guestRoot {
		t.Fatalf("RUNFILES_DIR = %q, want %q", env["RUNFILES_DIR"], guestRoot)
	}
	for name, want := range map[string]string{
		"_main/alias dir/leaf":    "aliased data",
		"_main/empty":             "",
		"root/tree/nested/result": "tree contents",
		"_repo_mapping":           ",dependency,dependency+\n",
	} {
		if got, err := stage.ReadFile(name); err != nil || string(got) != want {
			t.Errorf("staged %q = %q, %v; want %q", name, got, err, want)
		}
	}
	if _, err := stage.Stat("guest_vm"); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("host runtime in the payload tree: %v", err)
	}
}

func TestCopyOutputTreeRejectsSymlinkEscapingThroughAnotherLink(t *testing.T) {
	_, err := exportTestTree(t, "here/..")
	if err == nil {
		t.Fatal("export succeeded with a symbolic link resolving outside the declared tree")
	}
}

func TestCopyOutputTreeKeepsInTreeSymlink(t *testing.T) {
	dest, err := exportTestTree(t, "here/result.txt")
	if err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(dest, "alias")
	if got, err := os.Readlink(link); err != nil || got != "here/result.txt" {
		t.Fatalf("exported symlink = %q, %v; want here/result.txt", got, err)
	}
	if got, err := os.ReadFile(link); err != nil || string(got) != "result" {
		t.Fatalf("exported symlink contents = %q, %v; want result", got, err)
	}
}

func exportTestTree(t *testing.T, target string) (string, error) {
	t.Helper()
	stagePath := t.TempDir()
	tree := filepath.Join(stagePath, "tree")
	if err := os.Mkdir(tree, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(tree, "result.txt"), []byte("result"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(".", filepath.Join(tree, "here")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(target, filepath.Join(tree, "alias")); err != nil {
		t.Fatal(err)
	}
	stage, err := os.OpenRoot(stagePath)
	if err != nil {
		t.Fatal(err)
	}
	defer stage.Close()
	dest := t.TempDir()
	return dest, copyOutput(t.Context(), stage, output{Src: "tree", Dest: dest, Directory: true})
}
