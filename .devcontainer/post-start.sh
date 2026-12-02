#!/usr/bin/env bash
#
# Runs on every start of the dotfiles Dev Container.
#
# The Git identity check lives here rather than in install.sh, which Dev
# Containers run on create: they copy the host's ~/.gitconfig in during that
# install, so a check there can run before the identity arrives and warn
# falsely. By postStartCommand the copy has finished.

set -euo pipefail

declare -A placeholder=([user.name]="Your Name" [user.email]="you@example.com")
fix=()
for key in user.name user.email; do
    if [[ -z "$(git config --get "$key" || true)" ]]; then
        echo "  ❗ [git] $key not set; commits will fail until it is"
        fix+=("git config --global $key \"${placeholder[$key]}\"")
    fi
done

if (( ${#fix[@]} )); then
    echo "  👉 [git] Set it in the host's ~/.gitconfig (Dev Containers copy it in) and reopen the container, or run:"
    # On a line of its own so it can be copied whole.
    cmd="${fix[0]}"
    [[ ${#fix[@]} -gt 1 ]] && cmd+=" && ${fix[1]}"
    echo "    $cmd"
else
    echo "  ✅ [git] Identity set: $(git config --get user.name)"
fi
