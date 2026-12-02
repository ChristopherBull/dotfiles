#!/usr/bin/env bash
#
# Runs install.sh --dry-run against a throwaway HOME and fails if anything
# changed: files under that HOME, this repo (working tree and git config),
# /etc/shells or the installed packages. CI runs it; it's safe to run locally.
#
# Uses GNU stat, so it runs on Linux only.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

home="$(mktemp -d)"
log="$(mktemp)"
trap 'rm -rf "$home" "$log"' EXIT

# Existing files, so the rc-file, merge and link paths have something to report.
mkdir -p "$home/.claude" "$home/.config/fish"
printf '# existing\n' > "$home/.bashrc"
printf '# existing\n' > "$home/.zshrc"
printf '# existing\n' > "$home/.config/fish/config.fish"
printf '{\n  "permissions": {\n    "allow": ["Bash(ls)"]\n  }\n}\n' > "$home/.claude/settings.json"

snapshot() {
    (cd "$home" && find . -exec stat -c '%n %F %a %s %Y' {} + | sort)
    (cd "$home" && find . -type f -exec sha256sum {} + | sort)
    # The working tree by content and metadata: git status alone misses a
    # further change to an already-modified file.
    find . -path ./.git -prune -o -exec stat -c '%n %F %a %s %Y' {} + | sort
    find . -path ./.git -prune -o -type f -exec sha256sum {} + | sort
    git config --local --list
    if [[ -f /etc/shells ]]; then sha256sum /etc/shells; fi
    if command -v dpkg-query >/dev/null 2>&1; then dpkg-query -W | sha256sum; fi
    if command -v pacman >/dev/null 2>&1; then pacman -Q | sha256sum; fi
}

before="$(snapshot)"
# Unset the XDG paths too, so nothing resolves to the real home's config.
if ! env -u XDG_CONFIG_HOME -u XDG_DATA_HOME HOME="$home" ./install.sh --dry-run > "$log" 2>&1; then
    cat "$log"
    echo "❗ install.sh --dry-run exited with an error"
    exit 1
fi
after="$(snapshot)"

cat "$log"
echo ""
if [[ "$before" != "$after" ]]; then
    echo "❗ The dry run changed something:"
    diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") || true
    exit 1
fi
if ! grep -q "Dry run complete; nothing was changed" "$log"; then
    echo "❗ The dry run didn't finish"
    exit 1
fi
echo "✅ The dry run changed nothing"
