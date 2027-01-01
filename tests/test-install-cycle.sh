#!/usr/bin/env bash
#
# test-install-cycle.sh — End-to-end install/uninstall test for NEXUS.
#
# Runs setup and teardown in an isolated fake $HOME to verify the full
# new-user experience without touching real config.
#
# Usage:
#   bash tests/test-install-cycle.sh           # from repo root
#   bash tests/test-install-cycle.sh --verbose  # show all assertions
#
set -euo pipefail

VERBOSE=0
[[ "${1:-}" == "--verbose" ]] && VERBOSE=1

# ── Locate the repo ──────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# ── Test scaffolding ─────────────────────────────────────────────────
PASS=0
FAIL=0

pass() {
    PASS=$((PASS + 1))
    if [[ "$VERBOSE" -eq 1 ]]; then
        echo "  PASS: $1"
    fi
}

fail() {
    FAIL=$((FAIL + 1))
    echo "  FAIL: $1"
}

assert_link_exists() {
    local path="$1" label="${2:-$1}"
    if [ -L "$path" ]; then pass "$label is a symlink"
    else fail "$label is not a symlink"; fi
}

assert_link_resolves() {
    local path="$1" label="${2:-$1}"
    if [ -e "$path" ]; then pass "$label resolves"
    else fail "$label is broken (dangling symlink)"; fi
}

assert_link_target() {
    local path="$1" expected="$2" label="${3:-$1}"
    local actual
    actual="$(readlink "$path" 2>/dev/null || echo "")"
    if [ "$actual" = "$expected" ]; then pass "$label -> $expected"
    else fail "$label points to '$actual', expected '$expected'"; fi
}

assert_not_exists() {
    local path="$1" label="${2:-$1}"
    if [ ! -e "$path" ] && [ ! -L "$path" ]; then pass "$label does not exist"
    else fail "$label still exists"; fi
}

assert_file_exists() {
    local path="$1" label="${2:-$1}"
    if [ -f "$path" ]; then pass "$label exists"
    else fail "$label missing"; fi
}

# Kiro steering is installed as a marked copy, not a symlink (KiroCrew refuses
# symlinked steering). Keep the marker in sync with setup-nexus.sh.
NEXUS_COPY_MARKER="<!-- Installed by agent-nexus. Edit core/kiro-nexus-steering.md and re-run setup-nexus.sh. -->"
assert_nexus_copy() {
    local path="$1" source="$2" label="${3:-$1}"
    if [ -L "$path" ] || [ ! -f "$path" ]; then fail "$label is not a regular file"; return; fi
    if cmp -s "$path" <(cat "$source"; printf '\n%s\n' "$NEXUS_COPY_MARKER"); then pass "$label is a current copy of $source"
    else fail "$label does not match $source plus the NEXUS marker"; fi
}

assert_dir_exists() {
    local path="$1" label="${2:-$1}"
    if [ -d "$path" ]; then pass "$label exists"
    else fail "$label missing"; fi
}

# ── Create isolated HOME ────────────────────────────────────────────
FAKE_HOME="$(mktemp -d)"
trap 'chmod -R u+w "$FAKE_HOME" 2>/dev/null; rm -rf "$FAKE_HOME"' EXIT

# Clone the repo into the fake HOME at an unusual path to prove
# that hardcoded paths would break.
FAKE_REPO="$FAKE_HOME/my-stuff/nexus"
mkdir -p "$(dirname "$FAKE_REPO")"
cp -r "$REPO_ROOT" "$FAKE_REPO"
# Prove setup installs the MCP server's dependencies itself.
rm -rf "$FAKE_REPO/tools/mcp/node_modules"

# Stub the claude CLI so the test is hermetic: it keeps a registered-server
# list in a file instead of touching a real ~/.claude.json.
FAKE_BIN="$FAKE_HOME/fake-bin"
CLAUDE_STATE="$FAKE_HOME/claude-mcp-servers"
mkdir -p "$FAKE_BIN"
cat > "$FAKE_BIN/claude" <<'STUB'
#!/usr/bin/env bash
state="$CLAUDE_STUB_STATE"
touch "$state"
[ "$1" = "mcp" ] || exit 2
case "$2" in
    get)    grep -qx "$3" "$state" ;;
    add)    name="$5"; grep -qx "$name" "$state" || echo "$name" >> "$state" ;;
    remove) name="$5"; grep -vx "$name" "$state" > "$state.tmp" || true; mv "$state.tmp" "$state" ;;
    *)      exit 2 ;;
esac
STUB
chmod +x "$FAKE_BIN/claude"
export PATH="$FAKE_BIN:$PATH"
export CLAUDE_STUB_STATE="$CLAUDE_STATE"

# ── Test 1: Fresh install ───────────────────────────────────────────
echo ""
echo "=== Test 1: Fresh install ==="
HOME="$FAKE_HOME" bash "$FAKE_REPO/setup-nexus.sh"

echo ""
echo "Checking symlinks..."

# Core files
for pair in \
    "$FAKE_HOME/.gemini/GEMINI.md:$FAKE_REPO/core/NEXUS.md" \
    "$FAKE_HOME/.claude/CLAUDE.md:$FAKE_REPO/core/CLAUDE.md"; do
    path="${pair%%:*}"
    target="${pair##*:}"
    label="$(basename "$(dirname "$path")")/$(basename "$path")"
    assert_link_exists  "$path"   "$label"
    assert_link_target  "$path"   "$target" "$label"
    assert_link_resolves "$path"  "$label"
done
assert_nexus_copy "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md" "$FAKE_REPO/core/kiro-nexus-steering.md" "steering/nexus-orchestrator.md"

# Config directories
for dir in core personas tools prompts agent-memory; do
    path="$FAKE_HOME/.config/nexus/$dir"
    assert_link_exists   "$path"              "config/$dir"
    assert_link_target   "$path" "$FAKE_REPO/$dir" "config/$dir"
    assert_link_resolves "$path"              "config/$dir"
done

# core/CLAUDE.md imports this path; it must resolve for Claude Code to load NEXUS.
claude_import="$(sed -n 's/^@//p' "$FAKE_REPO/core/CLAUDE.md" | head -1)"
claude_import="${claude_import/#\~/$FAKE_HOME}"
assert_file_exists "$claude_import" "CLAUDE.md import ($claude_import)"

# MCP server dependencies
assert_dir_exists "$FAKE_REPO/tools/mcp/node_modules/@modelcontextprotocol/server" "mcp node_modules server"
assert_dir_exists "$FAKE_REPO/tools/mcp/node_modules/zod" "mcp node_modules zod"

# Claude Code MCP registration (via stubbed claude CLI)
if grep -qx 'nexus-ollama' "$CLAUDE_STATE" 2>/dev/null; then
    pass "claude mcp registered nexus-ollama"
else
    fail "claude mcp did not register nexus-ollama"
fi

# Kiro MCP config
assert_file_exists "$FAKE_HOME/.kiro/settings/mcp.json" "kiro mcp.json"
if grep -q '"nexus-ollama"' "$FAKE_HOME/.kiro/settings/mcp.json" 2>/dev/null; then
    pass "kiro mcp.json contains nexus-ollama"
else
    fail "kiro mcp.json missing nexus-ollama entry"
fi

# Antigravity CLI (Gemini) MCP config
assert_file_exists "$FAKE_HOME/.gemini/config/mcp_config.json" "gemini mcp_config.json"
if grep -q '"nexus-ollama"' "$FAKE_HOME/.gemini/config/mcp_config.json" 2>/dev/null; then
    pass "gemini mcp_config.json contains nexus-ollama"
else
    fail "gemini mcp_config.json missing nexus-ollama entry"
fi

# ── Test 2: Idempotency ────────────────────────────────────────────
echo ""
echo "=== Test 2: Idempotent re-run ==="
HOME="$FAKE_HOME" bash "$FAKE_REPO/setup-nexus.sh"

# Same checks — nothing should have broken.
for pair in \
    "$FAKE_HOME/.gemini/GEMINI.md:$FAKE_REPO/core/NEXUS.md" \
    "$FAKE_HOME/.claude/CLAUDE.md:$FAKE_REPO/core/CLAUDE.md"; do
    path="${pair%%:*}"
    target="${pair##*:}"
    label="idempotent $(basename "$path")"
    assert_link_exists   "$path"   "$label"
    assert_link_target   "$path"   "$target" "$label"
done
assert_nexus_copy "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md" "$FAKE_REPO/core/kiro-nexus-steering.md" "idempotent nexus-orchestrator.md"
assert_not_exists "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md.bak" "idempotent re-run does not back up the NEXUS copy"

# Upgrade: a symlink left by an older setup is replaced by a copy, not backed up.
ln -sfn "$FAKE_REPO/core/kiro-nexus-steering.md" "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md"
HOME="$FAKE_HOME" bash "$FAKE_REPO/setup-nexus.sh" > /dev/null
assert_nexus_copy "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md" "$FAKE_REPO/core/kiro-nexus-steering.md" "legacy symlink upgraded to copy"
assert_not_exists "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md.bak" "legacy symlink not backed up"

# A changed source refreshes the copy in place.
echo "edited" >> "$FAKE_REPO/core/kiro-nexus-steering.md"
HOME="$FAKE_HOME" bash "$FAKE_REPO/setup-nexus.sh" > /dev/null
assert_nexus_copy "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md" "$FAKE_REPO/core/kiro-nexus-steering.md" "copy refreshed after source edit"
assert_not_exists "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md.bak" "refresh does not back up the NEXUS copy"

for dir in core personas tools prompts agent-memory; do
    path="$FAKE_HOME/.config/nexus/$dir"
    assert_link_exists   "$path"              "idempotent config/$dir"
    assert_link_target   "$path" "$FAKE_REPO/$dir" "idempotent config/$dir"
done

# MCP configs should still be there and unchanged
assert_file_exists "$FAKE_HOME/.kiro/settings/mcp.json" "idempotent kiro mcp.json"
assert_file_exists "$FAKE_HOME/.gemini/config/mcp_config.json" "idempotent gemini mcp_config.json"

# ── Test 3: Backup & restore of pre-existing files ──────────────────
echo ""
echo "=== Test 3: Backup and restore ==="

# Tear down first, then plant fake pre-existing configs.
HOME="$FAKE_HOME" bash "$FAKE_REPO/teardown-nexus.sh" > /dev/null 2>&1

mkdir -p "$FAKE_HOME/.gemini/config"
echo '{"mcpServers":{"custom-gemini":{"command":"echo","args":["hi"]}},"customKey":true}' > "$FAKE_HOME/.gemini/config/mcp_config.json"
chmod 444 "$FAKE_HOME/.gemini/config/mcp_config.json"

mkdir -p "$FAKE_HOME/.kiro/settings"
echo '{"mcpServers":{"custom-kiro":{"command":"echo","args":["hi"]}}}' > "$FAKE_HOME/.kiro/settings/mcp.json"

mkdir -p "$FAKE_HOME/.gemini"
echo "user gemini config" > "$FAKE_HOME/.gemini/GEMINI.md"
mkdir -p "$FAKE_HOME/.claude"
echo "user claude config" > "$FAKE_HOME/.claude/CLAUDE.md"
mkdir -p "$FAKE_HOME/.kiro/steering"
echo "user kiro config" > "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md"

# Setup should back these up and merge MCP configs even with read-only permissions.
HOME="$FAKE_HOME" bash "$FAKE_REPO/setup-nexus.sh"

assert_file_exists "$FAKE_HOME/.gemini/GEMINI.md.bak"               "GEMINI.md backup"
assert_file_exists "$FAKE_HOME/.claude/CLAUDE.md.bak"               "CLAUDE.md backup"
assert_file_exists "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md.bak" "kiro backup"

# MCP configs should now contain BOTH custom server and nexus-ollama
if grep -q '"custom-gemini"' "$FAKE_HOME/.gemini/config/mcp_config.json" && grep -q '"nexus-ollama"' "$FAKE_HOME/.gemini/config/mcp_config.json"; then
    pass "gemini mcp_config.json merged nexus-ollama and preserved custom-gemini"
else
    fail "gemini mcp_config.json missing custom-gemini or nexus-ollama"
fi

if grep -q '"custom-kiro"' "$FAKE_HOME/.kiro/settings/mcp.json" && grep -q '"nexus-ollama"' "$FAKE_HOME/.kiro/settings/mcp.json"; then
    pass "kiro mcp.json merged nexus-ollama and preserved custom-kiro"
else
    fail "kiro mcp.json missing custom-kiro or nexus-ollama"
fi

# Make gemini mcp_config.json read-only again before teardown to test teardown permission recovery
chmod 444 "$FAKE_HOME/.gemini/config/mcp_config.json"

# Teardown should restore them.
HOME="$FAKE_HOME" bash "$FAKE_REPO/teardown-nexus.sh"

assert_not_exists "$FAKE_HOME/.gemini/GEMINI.md.bak"    "GEMINI.md.bak removed after restore"
assert_not_exists "$FAKE_HOME/.claude/CLAUDE.md.bak"    "CLAUDE.md.bak removed after restore"

# Restored content should match the original.
if [ "$(cat "$FAKE_HOME/.gemini/GEMINI.md")" = "user gemini config" ]; then
    pass "GEMINI.md content restored"
else
    fail "GEMINI.md content not restored"
fi

if [ "$(cat "$FAKE_HOME/.claude/CLAUDE.md")" = "user claude config" ]; then
    pass "CLAUDE.md content restored"
else
    fail "CLAUDE.md content not restored"
fi

assert_not_exists "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md.bak" "kiro steering .bak removed after restore"
if [ "$(cat "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md")" = "user kiro config" ]; then
    pass "kiro steering content restored"
else
    fail "kiro steering content not restored"
fi

# Teardown never deletes a Kiro steering file NEXUS did not install.
HOME="$FAKE_HOME" bash "$FAKE_REPO/teardown-nexus.sh" > /dev/null 2>&1 || true
if [ "$(cat "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md" 2>/dev/null)" = "user kiro config" ]; then
    pass "teardown kept user-owned kiro steering"
else
    fail "teardown removed user-owned kiro steering"
fi

# Custom MCP servers and other keys must be preserved after teardown
assert_file_exists "$FAKE_HOME/.gemini/config/mcp_config.json" "gemini mcp_config.json preserved after teardown"
if grep -q '"custom-gemini"' "$FAKE_HOME/.gemini/config/mcp_config.json" && ! grep -q '"nexus-ollama"' "$FAKE_HOME/.gemini/config/mcp_config.json"; then
    pass "gemini mcp_config.json preserved custom server and pruned nexus-ollama"
else
    fail "gemini mcp_config.json did not preserve custom server correctly"
fi

if grep -q '"customKey"' "$FAKE_HOME/.gemini/config/mcp_config.json"; then
    pass "gemini mcp_config.json preserved non-mcp configuration keys"
else
    fail "gemini mcp_config.json lost non-mcp configuration keys"
fi

assert_file_exists "$FAKE_HOME/.kiro/settings/mcp.json" "kiro mcp.json preserved after teardown"
if grep -q '"custom-kiro"' "$FAKE_HOME/.kiro/settings/mcp.json" && ! grep -q '"nexus-ollama"' "$FAKE_HOME/.kiro/settings/mcp.json"; then
    pass "kiro mcp.json preserved custom server and pruned nexus-ollama"
else
    fail "kiro mcp.json did not preserve custom server correctly"
fi

# Verify that malformed JSON is not deleted on teardown
echo '{ "mcpServers": { "nexus-ollama": 1 }, broken_json: ' > "$FAKE_HOME/.gemini/config/mcp_config.json"
HOME="$FAKE_HOME" bash "$FAKE_REPO/teardown-nexus.sh" > /dev/null 2>&1 || true
assert_file_exists "$FAKE_HOME/.gemini/config/mcp_config.json" "malformed mcp_config.json not deleted on parse failure"
rm -f "$FAKE_HOME/.gemini/config/mcp_config.json"

# ── Test 4: Clean teardown from fresh install ───────────────────────
echo ""
echo "=== Test 4: Clean teardown (no pre-existing config) ==="

# Wipe and re-install fresh.
rm -rf "$FAKE_HOME/.gemini" "$FAKE_HOME/.claude" "$FAKE_HOME/.kiro" "$FAKE_HOME/.config/nexus"
HOME="$FAKE_HOME" bash "$FAKE_REPO/setup-nexus.sh"
HOME="$FAKE_HOME" bash "$FAKE_REPO/teardown-nexus.sh"

assert_not_exists "$FAKE_HOME/.gemini/GEMINI.md"                       "GEMINI.md removed"
assert_not_exists "$FAKE_HOME/.claude/CLAUDE.md"                       "CLAUDE.md removed"
assert_not_exists "$FAKE_HOME/.kiro/steering/nexus-orchestrator.md"    "kiro steering removed"

for dir in core personas tools prompts agent-memory; do
    assert_not_exists "$FAKE_HOME/.config/nexus/$dir" "config/$dir removed"
done

# MCP configs should be removed.
if ! grep -qx 'nexus-ollama' "$CLAUDE_STATE" 2>/dev/null; then
    pass "claude mcp nexus-ollama removed"
else
    fail "claude mcp nexus-ollama still registered"
fi
assert_not_exists "$FAKE_HOME/.kiro/settings/mcp.json" "kiro mcp.json removed"
assert_not_exists "$FAKE_HOME/.gemini/config/mcp_config.json" "gemini mcp_config.json removed"

# Empty dirs should be cleaned up.
assert_not_exists "$FAKE_HOME/.config/nexus" "\$HOME/.config/nexus cleaned up"
assert_not_exists "$FAKE_HOME/.kiro"         "\$HOME/.kiro cleaned up"
assert_not_exists "$FAKE_HOME/.gemini"       "\$HOME/.gemini cleaned up"

# ── Test 5: Setup fails gracefully on incomplete repo ───────────────
echo ""
echo "=== Test 5: Incomplete repo detection ==="

BROKEN_REPO="$FAKE_HOME/broken-nexus"
mkdir -p "$BROKEN_REPO"
cp "$FAKE_REPO/setup-nexus.sh" "$BROKEN_REPO/"

if HOME="$FAKE_HOME" bash "$BROKEN_REPO/setup-nexus.sh" 2>&1; then
    fail "Setup should have failed on incomplete repo"
else
    pass "Setup correctly rejected incomplete repo"
fi

# ── Results ─────────────────────────────────────────────────────────
echo ""
echo "════════════════════════════════════════"
echo "  Results: $PASS passed, $FAIL failed"
echo "════════════════════════════════════════"

if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
