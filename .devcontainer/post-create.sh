#!/usr/bin/env bash
#
# One-off setup for the dotfiles Dev Container, a sandbox for AI agents. CI's
# tools come from the features in devcontainer.json, so they're in the image.

set -euo pipefail

# The volume mounted at ~/.claude starts out owned by root, and the Claude
# Code installer below writes into it.
sudo chown -R "$(id -u):$(id -g)" "$HOME/.claude"

# Claude Code, with Anthropic's native installer rather than a feature: it
# installs to ~/.local/bin as this user, so it can update itself. Installed
# even when another claude exists (a feature added through VS Code's
# dev.containers.defaultFeatures, say); devcontainer.json puts ~/.local/bin
# first on PATH so this one wins.
if [[ ! -x "$HOME/.local/bin/claude" ]]; then
    curl -fsSL https://claude.ai/install.sh | bash
fi

# Agents commit here too, so run the repo's hooks (lint, secret scan,
# Conventional Commits). As in the installers, keep a hooksPath that's
# already set: the checkout is usually bind-mounted, so this writes the
# host's .git/config.
hooks_path="$(git config --get core.hooksPath || true)"
if [[ -z "$hooks_path" ]]; then
    git config --local core.hooksPath .githooks
elif [[ "$hooks_path" != ".githooks" ]]; then
    echo "core.hooksPath is already $hooks_path; leaving it alone"
fi

cat <<'MSG'

dotfiles Dev Container ready.
  - Claude Code:  claude  (uses CLAUDE_CODE_OAUTH_TOKEN from the host, or /login)
  - CI's checks:  VALIDATE_STRICT=1 scripts/validate.sh && scripts/test-dry-run.sh
MSG
