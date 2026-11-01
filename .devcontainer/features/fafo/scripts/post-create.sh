#!/usr/bin/env bash
set -euo pipefail

FAFO_DATA="/fafo-data"

# --- Volume ownership (mounted as root by Docker) ---
sudo chown -R "$(id -u):$(id -g)" "$FAFO_DATA"

# --- Subdirectories inside the volume ---
mkdir -p \
  "$FAFO_DATA/claude" \
  "$FAFO_DATA/gemini" \
  "$FAFO_DATA/codex" \
  "$FAFO_DATA/agents" \
  "$FAFO_DATA/opencode-data" \
  "$FAFO_DATA/opencode-config" \
  "$FAFO_DATA/npm-cache" \
  "$FAFO_DATA/claude-share" \
  "$FAFO_DATA/gh" \
  "$FAFO_DATA/zellij-config"

# --- Symlinks from expected paths into the volume ---
# Note: $HOME/.local/bin is NOT symlinked — claude installs there at image
# build time as a real directory, and symlinking would shadow the binary.
#
# Some of these target dirs (.claude, .local/share/claude, .npm) are created
# at image build time by the claude/npm installers running as the remote user.
# link_into_volume() migrates their contents into the volume (non-destructively,
# preserving any existing volume state) before replacing with the symlink.
link_into_volume() {
    local source="$1"  # path inside /fafo-data
    local target="$2"  # $HOME path that should become a symlink

    if [ -L "$target" ] && [ "$(readlink "$target")" = "$source" ]; then
        return  # already correct
    fi

    if [ -d "$target" ] && [ ! -L "$target" ]; then
        # Drop any broken symlinks from prior runs, then merge into the volume
        find "$target" -xtype l -delete 2>/dev/null || true
        mkdir -p "$source"
        cp -an "$target"/. "$source"/ 2>/dev/null || true
        rm -rf "$target"
    fi

    ln -sfn "$source" "$target"
}

mkdir -p "$HOME/.local" "$HOME/.local/share" "$HOME/.config"

link_into_volume "$FAFO_DATA/claude"           "$HOME/.claude"
link_into_volume "$FAFO_DATA/gemini"           "$HOME/.gemini"
link_into_volume "$FAFO_DATA/codex"            "$HOME/.codex"
link_into_volume "$FAFO_DATA/agents"           "$HOME/.agents"
link_into_volume "$FAFO_DATA/npm-cache"        "$HOME/.npm"
link_into_volume "$FAFO_DATA/claude-share"     "$HOME/.local/share/claude"
link_into_volume "$FAFO_DATA/opencode-data"    "$HOME/.local/share/opencode"
link_into_volume "$FAFO_DATA/opencode-config"  "$HOME/.config/opencode"
# opencode: ~/.local/state/opencode is deliberately not persisted — it holds the
# per-container background-service registration (service.json) and locks, which
# would be stale after a rebuild.
link_into_volume "$FAFO_DATA/gh"               "$HOME/.config/gh"
# zellij: config + layouts only. ~/.cache/zellij is deliberately not persisted —
# it's regenerable and version-keyed, so a stale cache is worse than none.
link_into_volume "$FAFO_DATA/zellij-config"    "$HOME/.config/zellij"

# --- Shared Claude login (initializeCommand + mounts in devcontainer.json) ---
# The host's ~/.config/fafo/claude/.credentials.json is bind-mounted over the
# volume's copy. If the host file was missing when the container was created,
# Docker puts a directory there instead and Claude silently stays logged out.
if [ -d "$FAFO_DATA/claude/.credentials.json" ]; then
  echo "⚠ Shared Claude login is broken: ~/.claude/.credentials.json is a directory."
  echo "  On the host run: rm -rf ~/.config/fafo/claude/.credentials.json — then rebuild the devcontainer."
fi

# --- Skip Claude's first-run onboarding (theme picker + safety notice) ---
# Each project has its own volume, so every new project would otherwise start
# with onboarding. The per-folder trust prompt still shows. hasCompletedOnboarding
# is undocumented, so this is best-effort. The global config lives at
# ~/.claude/.claude.json because install.sh exports CLAUDE_CONFIG_DIR=$HOME/.claude.
# An unparseable existing file is left alone rather than overwritten.
node -e '
  const fs = require("fs"), f = process.argv[1];
  let j = {};
  if (fs.existsSync(f)) j = JSON.parse(fs.readFileSync(f, "utf8"));
  if (j.hasCompletedOnboarding !== true) {
    j.hasCompletedOnboarding = true;
    fs.writeFileSync(f, JSON.stringify(j, null, 2), { mode: 0o600 });
  }
' "$HOME/.claude/.claude.json" || echo "⚠ Claude onboarding skip failed (non-fatal)"

# --- Install/update AI agent skills (best-effort — failures don't block container startup) ---

echo "=== Setting up AI agent skills ==="

# --- Superpowers for Claude Code ---
if ! claude plugin marketplace list 2>/dev/null | grep -q "claude-plugins-official"; then
  echo "Adding Claude plugins marketplace..."
  claude plugin marketplace add anthropics/claude-plugins-official || echo "⚠ Claude marketplace add failed (non-fatal)"
fi
if claude plugin list 2>/dev/null | grep -q "superpowers"; then
  echo "Updating superpowers for Claude..."
  claude plugin update superpowers@claude-plugins-official || echo "⚠ Claude superpowers update failed (non-fatal)"
else
  echo "Installing superpowers for Claude..."
  claude plugin install superpowers@claude-plugins-official || echo "⚠ Claude superpowers install failed (non-fatal)"
fi

# --- Codex plugin for Claude Code (provides /codex:rescue, /codex:review etc) ---
if ! claude plugin marketplace list 2>/dev/null | grep -q "openai-codex"; then
  echo "Adding Codex plugin marketplace..."
  claude plugin marketplace add openai/codex-plugin-cc || echo "⚠ Codex marketplace add failed (non-fatal)"
fi
if claude plugin list 2>/dev/null | grep -q "codex@openai-codex"; then
  echo "Updating codex plugin for Claude..."
  claude plugin update codex@openai-codex || echo "⚠ Codex plugin update failed (non-fatal)"
else
  echo "Installing codex plugin for Claude..."
  claude plugin install codex@openai-codex || echo "⚠ Codex plugin install failed (non-fatal)"
fi

# --- DeepWiki MCP for Claude (free, no-auth, public-repo wiki + Q&A) ---
# Skip if already present so a user-initiated `claude mcp remove deepwiki` sticks
# across rebuilds — the user config lives in the persisted fafo-data volume.
if ! claude mcp get deepwiki >/dev/null 2>&1; then
  echo "Adding DeepWiki MCP server to Claude..."
  claude mcp add -s user -t http deepwiki https://mcp.deepwiki.com/mcp \
    || echo "⚠ Claude deepwiki MCP add failed (non-fatal)"
fi

# --- Antigravity (gemini-cli's successor) has no superpowers plugin. Clean up
#     the now-orphan gemini-cli extension if a persisted volume still has it. ---
rm -rf "$HOME/.gemini/extensions/superpowers"

# --- Superpowers for Codex (official curated plugin) ---
# Migrate away from the previous git-clone install if a persisted volume
# still has it around. Safe on fresh installs.
rm -rf "$HOME/.codex/superpowers"
rm -f "$HOME/.agents/skills/superpowers"

# The devcontainer is the isolation boundary for local agents. Keep Codex in
# full-access mode inside it so nested flows such as Claude's /codex:review do
# not block on Codex sandbox prompts that Claude cannot answer.
CODEX_CONFIG="$HOME/.codex/config.toml"
mkdir -p "$(dirname "$CODEX_CONFIG")"
touch "$CODEX_CONFIG"

# Remove the deprecated sandbox fallback re-created by older versions of this
# setup script. Do this before any Codex command reads the persisted config.
sed -i '/^[[:space:]]*use_legacy_landlock[[:space:]]*=/d' "$CODEX_CONFIG"

ensure_top_level_toml_key() {
  local key="$1"
  local value="$2"

  if grep -qE "^${key}[[:space:]]*=" "$CODEX_CONFIG"; then
    sed -i -E "s|^${key}[[:space:]]*=.*|${key} = ${value}|" "$CODEX_CONFIG"
    return
  fi

  awk -v line="${key} = ${value}" '
    !inserted && /^\[/ { print line; inserted = 1 }
    { print }
    END { if (!inserted) print line }
  ' "$CODEX_CONFIG" > "${CODEX_CONFIG}.tmp"
  mv "${CODEX_CONFIG}.tmp" "$CODEX_CONFIG"
}

ensure_top_level_toml_key sandbox_mode '"danger-full-access"'
ensure_top_level_toml_key approval_policy '"never"'

enable_codex_feature_flag() {
  local key="$1"

  if grep -qE "^[[:space:]]*${key}[[:space:]]*=" "$CODEX_CONFIG"; then
    sed -i -E "s|^[[:space:]]*${key}[[:space:]]*=.*|${key} = true|" "$CODEX_CONFIG"
    return
  fi

  if grep -q '^\[features\]' "$CODEX_CONFIG"; then
    sed -i "/^\[features\]/a ${key} = true" "$CODEX_CONFIG"
    return
  fi

  printf '\n[features]\n%s = true\n' "$key" >> "$CODEX_CONFIG"
}

# Codex auto-syncs the openai/plugins repo to ~/.codex/.tmp/plugins on any
# invocation. Trigger that sync explicitly so `codex plugin add` can resolve
# `superpowers@openai-curated` at build time.
codex plugin marketplace list >/dev/null 2>&1 || true

# `codex plugin add` is idempotent — re-running upgrades to the curated version.
echo "Installing/updating superpowers for Codex..."
codex plugin add superpowers@openai-curated || echo "⚠ Codex superpowers install failed (non-fatal)"
# Enable multi-agent for subagent skills (dispatching-parallel-agents, subagent-driven-development)
enable_codex_feature_flag multi_agent
# Enable Codex memories so context (preferences, conventions, pitfalls) carries
# across threads. Not available in EEA/UK/CH at launch. Required team rules still
# belong in AGENTS.md — memories are a local recall layer, not the source of truth.
# https://developers.openai.com/codex/memories
enable_codex_feature_flag memories

# --- DeepWiki MCP for Codex (free, no-auth, public-repo wiki + Q&A) ---
# Skip if already present so a user-initiated `codex mcp remove deepwiki` sticks
# across rebuilds — the global config lives in the persisted fafo-data volume.
if ! codex mcp get deepwiki >/dev/null 2>&1; then
  echo "Adding DeepWiki MCP server to Codex..."
  codex mcp add deepwiki --url https://mcp.deepwiki.com/mcp \
    || echo "⚠ Codex deepwiki MCP add failed (non-fatal)"
fi

# --- Superpowers for OpenCode (v2 plugin API; needs superpowers >= 6.4.1) ---
# Migrate away from the opencode v1 install: older fafo builds wrote superpowers
# under v1's singular "plugin" key, which v2's `plugin add`/`remove` don't
# manage. Strip that entry so the config only carries the v2 "plugins" one.
for f in "$HOME/.config/opencode/opencode.json" "$HOME/.config/opencode/opencode.jsonc"; do
  if [ -f "$f" ]; then
    sed -i '/"plugin"[[:space:]]*:/,/\]/{/obra\/superpowers/d}' "$f"
  fi
done

# `opencode plugin add` is idempotent. ~/.cache/opencode isn't persisted, so
# each rebuild fetches the latest superpowers commit on first load.
echo "Installing superpowers for OpenCode..."
opencode plugin add "superpowers@git+https://github.com/obra/superpowers.git" || echo "⚠ OpenCode superpowers install failed (non-fatal)"
