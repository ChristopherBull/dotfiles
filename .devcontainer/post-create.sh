#!/usr/bin/env bash
#
# One-off setup for the dotfiles Dev Container, a sandbox for AI agents. CI's
# tools come from the features in devcontainer.json, so they're in the image.

set -euo pipefail

# The volume mounted at ~/.claude starts out owned by root, and the Claude
# Code installer below writes into it.
sudo chown -R "$(id -u):$(id -g)" "$HOME/.claude"

# Claude Code, with Anthropic's native installer rather than a feature: it
# installs to ~/.local/bin as this user, so it can update itself.
if ! command -v claude >/dev/null && [[ ! -x "$HOME/.local/bin/claude" ]]; then
    curl -fsSL https://claude.ai/install.sh | bash
fi

# Agents commit here too, so run the repo's hooks (lint, secret scan,
# Conventional Commits). Repo-local, as the installers set it.
git config --local core.hooksPath .githooks

cat <<'MSG'

dotfiles Dev Container ready.
  - Claude Code:  claude  (uses CLAUDE_CODE_OAUTH_TOKEN from the host, or /login)
  - CI's checks:  VALIDATE_STRICT=1 scripts/validate.sh && scripts/test-dry-run.sh
MSG
