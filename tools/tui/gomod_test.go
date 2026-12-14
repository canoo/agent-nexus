package main

import (
	"os"
	"strconv"
	"strings"
	"testing"
)

// goModGoDirective reads the `go` directive from the module's go.mod. The
// test binary runs from tools/tui, so go.mod sits next to the sources.
func goModGoDirective(t *testing.T) string {
	t.Helper()
	data, err := os.ReadFile("go.mod")
	if err != nil {
		t.Fatalf("read go.mod: %v", err)
	}
	for _, line := range strings.Split(string(data), "\n") {
		fields := strings.Fields(strings.TrimSpace(line))
		if len(fields) >= 2 && fields[0] == "go" && !strings.HasPrefix(fields[1], "//") {
			return fields[1]
		}
	}
	t.Fatal("go.mod has no `go` directive")
	return ""
}

// parseGoVersion splits a `go` directive value like "1.27.4" into numbers.
// Missing parts count as zero, so "1.27" parses as 1.27.0.
func parseGoVersion(t *testing.T, version string) (major, minor, patch int) {
	t.Helper()
	parts := strings.Split(version, ".")
	for i, part := range parts {
		n, err := strconv.Atoi(part)
		if err != nil {
			t.Fatalf("go directive %q: component %q is not numeric", version, part)
		}
		switch i {
		case 0:
			major = n
		case 1:
			minor = n
		case 2:
			patch = n
		}
	}
	return major, minor, patch
}

// TestGoModDirectiveCoversCVE2026111943 guards the #117 fix: both the CI
// workflow and the GoReleaser release workflow select the Go toolchain from
// the `go` directive in tools/tui/go.mod, so the module must declare at
// least the first release that fixes CVE-2026-111943.
func TestGoModDirectiveCoversCVE2026111943(t *testing.T) {
	version := goModGoDirective(t)
	major, minor, patch := parseGoVersion(t, version)
	if major < 1 || (major == 1 && minor < 27) || (major == 1 && minor == 27 && patch < 4) {
		t.Fatalf("go directive = %s; CVE-2026-111943 requires Go 1.27.4 or a later patched toolchain", version)
	}
}
