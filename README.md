Modernized devcontainer setup with Claude, Codex, Antigravity, and opencode that's ready to run in YOLO mode. Pre-configured with [obra/superpowers](https://github.com/obra/superpowers) and sane defaults that persists logins, configs, and conversation history across container rebuilds. Just drop the `.devcontainer/` folder into any repo and you're good to go.

## Why

I found myself fighting with a swamp of configuration and long-build times every time I wanted to spin up a devcontainer for agentic coding: installing CLIs, configuring shell, setting up volumes for persistent state (like logins, conversation history, ...), and so on. It was inertia I didn't like.

## What's in the box

- **Coding CLIs** — Claude Code, Google Antigravity (`agy`, gemini-cli's successor), OpenAI Codex, opencode v2 — pre-installed with yolo-mode aliases
- **Superpowers** — [obra/superpowers](https://github.com/obra/superpowers) skills auto-installed for Claude, Codex, and opencode (Antigravity has no superpowers plugin yet)
- **`skills` CLI** — [vercel-labs/skills](https://github.com/vercel-labs/skills) package manager for agent skills — `skills add <pkg>` works across Claude, Codex, opencode, and more
- **DeepWiki MCP** — pre-wired for Claude and Codex for instant Q&A on any public GitHub repo
- **Persistent state** — named docker volume keeps your logins, configs, and conversation history across container rebuilds
- **Shared Claude login** — `/login` once in any FAFO devcontainer and every other project (new or existing) is logged in too
- **Shell** — zsh + starship + (fd, ripgrep, fzf, eza, zoxide) + lazygit (`lzg`) + lazydocker (`lzd`)


## YOLO Aliases

| Alias | What it runs |
|-------|-------------|
| `cy`  | `claude --dangerously-skip-permissions` |
| `csy` | `claude --dangerously-skip-permissions --model sonnet` |
| `ay`  | `agy --dangerously-skip-permissions` |
| `xy`  | `codex --yolo` |
| `opencode` | no alias needed — v2 allows all tools by default (asks only for paths outside the project and `.env` reads) |

## Quickstart

1. Copy `.devcontainer/` into your repo root (also works to update an existing FAFO scaffold to the latest — re-running replaces `.devcontainer/`, so back up any local edits first):

   ```bash
   rm -rf _fafo-tmp .devcontainer && \
   git clone --depth 1 https://github.com/epicwhale/fafo-devcontainer.git _fafo-tmp && \
   mv _fafo-tmp/.devcontainer . && rm -rf _fafo-tmp
   ```

2. Open in VS Code → **Dev Containers: Reopen in Container**
3. Start coding freely: type `cy`, `xy`, `ay`, or `opencode`

Using devcontainer cli? `devcontainer up` then `devcontainer exec zsh`.

## Shared Claude login

Each project keeps its own volume (history, memory, settings), but the Claude login is one file on the host — `~/.config/fafo/claude/.credentials.json` — bind-mounted into every FAFO devcontainer. Run `/login` once in any of them; every other container picks it up, including token refreshes in already-running sessions. It's a full login, so Remote Control and claude.ai plugins work.

- `initializeCommand` in `devcontainer.json` creates an empty placeholder on the host before the container starts. It never overwrites an existing login.
- This file is separate from your host's own `~/.claude` login. Don't copy credentials between them: refresh tokens rotate, so two copies log each other out.
- To keep a per-project login instead, delete `initializeCommand` and `mounts` from `devcontainer.json`.
