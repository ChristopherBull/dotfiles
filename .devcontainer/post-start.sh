#!/usr/bin/env bash
#
# Runs on every start of the dotfiles Dev Container.
#
# The Git identity check lives here rather than in install.sh, which Dev
# Containers run on create: they copy the host's ~/.gitconfig in during that
# install, so a check there can run before the identity arrives and warn
# falsely. By postStartCommand the copy has finished.

set -euo pipefail

missing=0
for key in user.name user.email; do
    if [[ -z "$(git config --get "$key" || true)" ]]; then
        echo "  ❗ [git] $key not set; commits will fail until it is"
        missing=1
    fi
done

if [[ "$missing" == 1 ]]; then
    echo "  👉 [git] Set it in the host's ~/.gitconfig, which Dev Containers copy in, then reopen the container; or run: git config --global user.name \"Your Name\" && git config --global user.email \"you@example.com\""
else
    echo "  ✅ [git] Identity set: $(git config --get user.name)"
fi
