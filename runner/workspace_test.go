package main

import (
	"os"
	"path/filepath"
	"testing"
)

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
