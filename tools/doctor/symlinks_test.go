package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// writeIgnore creates a temp ignore file with the given patterns.
func writeIgnore(t *testing.T, patterns string) string {
	t.Helper()
	dir := t.TempDir()
	path := filepath.Join(dir, ".stow-global-ignore")
	if err := os.WriteFile(path, []byte(patterns), 0o644); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestMatchesIgnore(t *testing.T) {
	// Mirrors the real .stow-global-ignore.
	ignore := writeIgnore(t, "\\.DS_Store\n\\.git\n\\.gitignore\n\\.gitmodules\n^/README.*\n^/LICENSE.*\n")

	cases := []struct {
		rel  string
		want bool
		why  string
	}{
		{".git", true, "the .git dir is ignored exactly"},
		{".DS_Store", true, "basename pattern matches"},
		{"sub/.DS_Store", true, "basename pattern matches in subdir"},
		{".gitignore", true, "ignored by its own \\.gitignore pattern"},
		{".gitmodules", true, "ignored by its own pattern"},
		// The regression: \.git must NOT swallow these via substring matching.
		{".gitconfig.template", false, "\\.git must not match .gitconfig.template"},
		{"git/.gitconfig.template", false, "same, with a package prefix"},
		{".gitconfig", false, "\\.git must not match .gitconfig"},
		{".gitmessage.template", false, "\\.git must not match .gitmessage.template"},
		// ^/ patterns are anchored to the package root.
		{"README.md", true, "^/README.* matches at package root"},
		{"sub/README.md", false, "^/README.* does not match nested README"},
	}

	for _, c := range cases {
		if got := matchesIgnore(c.rel, ignore); got != c.want {
			t.Errorf("matchesIgnore(%q) = %v, want %v — %s", c.rel, got, c.want, c.why)
		}
	}
}

func TestApplyDotfiles(t *testing.T) {
	cases := map[string]string{
		".zshrc":                 ".zshrc",               // real dotfile name, unchanged
		".config/zsh/init.zsh":   ".config/zsh/init.zsh", // unchanged
		"dot-zshrc":              ".zshrc",               // dot- prefix transformed
		"dot-config/dot-foo/bar": ".config/.foo/bar",     // each component transformed
	}
	for in, want := range cases {
		if got := applyDotfiles(in); got != filepath.FromSlash(want) {
			t.Errorf("applyDotfiles(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestSkipPackage(t *testing.T) {
	cases := []struct {
		pkg, goos string
		want      bool
	}{
		{"/repo/config/aerospace", "linux", true},
		{"/repo/config/aerospace", "darwin", false},
		{"/repo/config/hyprland", "darwin", true},
		{"/repo/config/hyprland", "linux", false},
		{"/repo/config/zsh", "linux", false},
		{"/repo/config/zsh", "darwin", false},
	}
	for _, c := range cases {
		if got := skipPackage(c.pkg, c.goos); got != c.want {
			t.Errorf("skipPackage(%q, %q) = %v, want %v", c.pkg, c.goos, got, c.want)
		}
	}
}

// TestOSOnlyPackagesMatchReadme keeps osOnlyPackages in step with the
// "# Mac-specific" and "# Linux-specific" stow lines in README.md.
func TestOSOnlyPackagesMatchReadme(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "README.md"))
	if err != nil {
		t.Fatal(err)
	}
	headings := map[string]string{"# Mac-specific": "darwin", "# Linux-specific": "linux"}
	readme := map[string]string{}
	lines := strings.Split(string(raw), "\n")
	for i, line := range lines {
		goos, ok := headings[strings.TrimSpace(line)]
		if !ok || i+1 >= len(lines) {
			continue
		}
		fields := strings.Fields(lines[i+1])
		if len(fields) == 0 || fields[0] != "stow" {
			t.Fatalf("README.md: %q is not followed by a stow line", line)
		}
		for _, pkg := range fields[1:] {
			readme[pkg] = goos
		}
	}
	if len(readme) == 0 {
		t.Fatal("README.md: no Mac-specific or Linux-specific stow lines found")
	}
	for pkg, goos := range readme {
		if osOnlyPackages[pkg] != goos {
			t.Errorf("README.md stows %q only on %s, but osOnlyPackages has %q", pkg, goos, osOnlyPackages[pkg])
		}
	}
	for pkg, goos := range osOnlyPackages {
		if readme[pkg] != goos {
			t.Errorf("osOnlyPackages has %q for %s, but README.md does not list it there", pkg, goos)
		}
	}
	// Every listed package must exist in config/.
	for pkg := range osOnlyPackages {
		if fi, err := os.Stat(filepath.Join("..", "..", "config", pkg)); err != nil || !fi.IsDir() {
			t.Errorf("osOnlyPackages lists %q, but config/%s is not a package", pkg, pkg)
		}
	}
}
