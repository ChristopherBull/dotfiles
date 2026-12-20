#!/usr/bin/env bash

set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# -----------------------------------------------------------------------------
# Arguments
# -----------------------------------------------------------------------------

usage() {
    cat <<'EOF'
Usage: install.sh [--sudo] [--dry-run]

Runs non-interactively by default: steps that need root only run as root or
through sudo that needs no password (e.g. Dev Containers), and are otherwise
skipped with a hint.

  --sudo      Allow sudo to prompt for a password (same as DOTFILES_SUDO=1)
  --dry-run   Show what would change without changing anything
              (same as DOTFILES_DRY_RUN=1)
  -h, --help  Show this help
EOF
}

ALLOW_SUDO_PROMPT="${DOTFILES_SUDO:-0}"
DRY_RUN="${DOTFILES_DRY_RUN:-0}"

for arg in "$@"; do
    case "$arg" in
        --sudo) ALLOW_SUDO_PROMPT=1 ;;
        --dry-run) DRY_RUN=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
    esac
done

# Tools queried along the way keep state, caches and logs of their own (gh
# writes a device ID, npm a log per command). In a dry run, send those to a
# throwaway folder so nothing under $HOME changes.
if [[ "$DRY_RUN" == 1 ]]; then
    DRY_RUN_SCRATCH="$(mktemp -d)"
    trap 'rm -rf "$DRY_RUN_SCRATCH"' EXIT
    export XDG_STATE_HOME="$DRY_RUN_SCRATCH/state"
    export XDG_CACHE_HOME="$DRY_RUN_SCRATCH/cache"
    export npm_config_cache="$DRY_RUN_SCRATCH/npm"
fi

# -----------------------------------------------------------------------------
# Start
# -----------------------------------------------------------------------------

echo ""
echo "🚀 Starting dotfiles installation"
if [[ "$DRY_RUN" == 1 ]]; then
    echo "🔍 Dry run: showing what would change; nothing is written. Checks see the"
    echo "   machine as it is now, so a tool an earlier step would install may still"
    echo "   show as missing later on."
fi

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------

# True in a dry run. Every change goes through a check of this, so the run
# reports it ("Would ...") instead of making it.
dry_run() {
    [[ "$DRY_RUN" == 1 ]]
}

# Prints what a dry run would change: would <label> <what>.
would() {
    local label="$1"
    shift
    echo "  🔍 [$label] Would $*"
}

# Writes $content to $target via a temp file, then prints $ok_msg or $fail_msg.
# A dry run prints the change as a unified diff instead.
write_atomic() {
    local label="$1" content="$2" target="$3" ok_msg="$4" fail_msg="$5"
    if dry_run; then
        if [[ -f "$target" ]] && printf '%s\n' "$content" | cmp -s - "$target"; then
            echo "  ✅ [$label] Already up to date: $target"
        else
            would "$label" "update $target:"
            diff -u -L "$target" -L "$target (new)" "$target" <(printf '%s\n' "$content") \
                | sed 's/^/      /' || true
        fi
        return 0
    fi
    if echo "$content" > "$target.tmp" && mv "$target.tmp" "$target"; then
        echo "$ok_msg"
    else
        echo "$fail_msg"
        rm -f "$target.tmp"
    fi
}

# Appends $line to $file if not already present (used by starship + ghostty sections).
add_line_if_missing() {
    local line="$1"
    local file="$2"

    touch "$file"
    grep -qxF "$line" "$file" || echo "$line" >> "$file"
}

# Rewrites any line exactly equal to $old as $new in $file, in place, so a
# changed line keeps its position (and its order relative to later lines)
# instead of being appended again. ENVIRON avoids awk's escape processing.
replace_line_if_present() {
    local label="$1" old="$2" new="$3" file="$4" tmp

    [[ -f "$file" ]] && grep -qxF "$old" "$file" || return 0
    if dry_run; then
        would "$label" "replace a line in $file:"
        echo "      - $old"
        echo "      + $new"
        return 0
    fi
    tmp="$(mktemp)"
    OLD="$old" NEW="$new" awk '$0 == ENVIRON["OLD"] { $0 = ENVIRON["NEW"] } { print }' "$file" > "$tmp" \
        && cat "$tmp" > "$file"
    rm -f "$tmp"
}

# Appends the shell-appropriate line to every installed shell's rc file,
# rather than guessing a single "current" shell — a machine can run more than
# one side by side (e.g. zsh in a devcontainer, fish at the desktop). Pass ""
# for a shell to skip it.
configure_for_installed_shells() {
    local label="$1" bash_line="$2" zsh_line="$3" fish_line="$4"

    # configure_shell <shell> <line> <rc file>
    configure_shell() {
        local shell="$1" line="$2" file="$3" shown
        [[ -n "$line" ]] && command -v "$shell" >/dev/null 2>&1 || return 0
        shown="~${file#"$HOME"}"
        if dry_run; then
            if [[ -f "$file" ]] && grep -qxF "$line" "$file"; then
                echo "  ✅ [$label] Already configured for $shell ($shown)"
            else
                would "$label" "add to $shown: $line"
            fi
            return 0
        fi
        mkdir -p "$(dirname "$file")"
        add_line_if_missing "$line" "$file"
        echo "  ✅ [$label] Configured for $shell ($shown)"
    }

    configure_shell bash "$bash_line" "$HOME/.bashrc"
    configure_shell zsh "$zsh_line" "$HOME/.zshrc"
    configure_shell fish "$fish_line" "$HOME/.config/fish/config.fish"
}

# Symlinks $target to $source (creating its folder), then prints $ok_msg.
# $flags defaults to -sf; pass -sfn when an existing link to a folder must be
# replaced rather than followed.
symlink() {
    local label="$1" source="$2" target="$3" ok_msg="$4" flags="${5:--sf}"
    # ln would put the link inside a real folder rather than replace it.
    if [[ -d "$target" && ! -L "$target" ]]; then
        echo "  ❌ [$label] $target is a directory; move it aside and re-run"
        return 1
    fi
    if dry_run; then
        if [[ -L "$target" && "$(readlink -f "$target")" == "$(readlink -f "$source")" ]]; then
            echo "  ✅ [$label] Already linked: $target"
        elif [[ -e "$target" && ! -L "$target" ]]; then
            would "$label" "replace the existing $target with a link to $source"
        else
            would "$label" "link $target -> $source"
        fi
        return 0
    fi
    mkdir -p "$(dirname "$target")"
    ln "$flags" "$source" "$target"
    echo "$ok_msg"
}

# Symlinks $target to $source. A file with content already at $target is
# moved to a timestamped .bak first, since the link would otherwise replace
# it; stale links and empty files are just replaced.
link_config() {
    local label="$1" source="$2" target="$3" backup=""

    if [[ ! -f "$source" ]]; then
        echo "  ❗ [$label] Missing source config: $source; skipping"
        return
    fi

    if [[ "$(readlink -f "$target")" == "$(readlink -f "$source")" ]]; then
        echo "  ✅ [$label] Config already linked at $target"
        return
    fi

    if [[ -d "$target" && ! -L "$target" ]]; then
        echo "  ❌ [$label] $target is a directory; move it aside and re-run"
        return 1
    fi

    if dry_run; then
        if [[ -s "$target" && ! -L "$target" ]]; then
            would "$label" "move the existing $target to $target.bak.<timestamp>"
        fi
        would "$label" "link $target -> $source"
        return 0
    fi

    if [[ -s "$target" && ! -L "$target" ]]; then
        backup="$target.bak.$(date +%Y%m%d%H%M%S)"
        if ! mv "$target" "$backup"; then
            echo "  ❌ [$label] Couldn't move the existing config to $backup; leaving it in place"
            return 1
        fi
        echo "  ...[$label] Backed up the existing config to $backup"
    fi

    mkdir -p "$(dirname "$target")"
    if ln -sfn "$source" "$target" \
        && [[ "$(readlink -f "$target")" == "$(readlink -f "$source")" ]]; then
        echo "  ✅ [$label] Config linked to $target"
    else
        echo "  ❌ [$label] Failed to link $target to $source"
        echo "  👉 [$label] Run: ln -sfn \"$source\" \"$target\""
        [[ -n "$backup" ]] && echo "  👉 [$label] Your previous config is at $backup"
        return 1
    fi
}

ROOT_HINT="re-run with --sudo to allow a sudo password prompt"

# True when root steps can run without breaking the non-interactive default.
can_root() {
    [[ "$EUID" -eq 0 ]] && return 0
    command -v sudo >/dev/null 2>&1 || return 1
    [[ "$ALLOW_SUDO_PROMPT" == "1" ]] || sudo -n true 2>/dev/null
}

# Runs a command as root; sudo may only prompt when --sudo was passed.
as_root() {
    # Callers report their own dry-run changes; this only guards against a
    # missed one. It never reads stdin, which may be the terminal.
    if dry_run; then
        echo "  🔍 [root] Would run as root: $*"
        return 0
    fi
    if [[ "$EUID" -eq 0 ]]; then
        "$@"
    elif [[ "$ALLOW_SUDO_PROMPT" == "1" ]]; then
        sudo "$@"
    else
        sudo -n "$@"
    fi
}

# Installs a package with the first supported package manager found. Pass a
# third argument when dnf/yum name it differently.
install_package() {
    local label="$1" pkg="$2" rpm_pkg="${3:-$2}" manager

    dry_run || echo "  ...[$label] Attempting installation"

    if command -v brew >/dev/null 2>&1; then
        manager=Homebrew
    elif ! can_root; then
        echo "  ❗ [$label] Installing needs root; $ROOT_HINT"
        return 1
    elif command -v apt-get >/dev/null 2>&1; then
        manager=apt-get
    elif command -v dnf >/dev/null 2>&1; then
        manager=dnf pkg="$rpm_pkg"
    elif command -v yum >/dev/null 2>&1; then
        manager=yum pkg="$rpm_pkg"
    elif command -v pacman >/dev/null 2>&1; then
        manager=pacman
    else
        echo "  ❌ [$label] No supported package manager found"
        return 1
    fi

    if dry_run; then
        would "$label" "install $pkg with $manager"
        return 0
    fi

    echo "  ...[$label] Using $manager"
    case "$manager" in
        Homebrew) brew install "$pkg" || return 1 ;;
        apt-get)
            as_root apt-get update -q || return 1
            as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "$pkg" || return 1
            ;;
        dnf) as_root dnf install -y "$pkg" || return 1 ;;
        yum) as_root yum install -y "$pkg" || return 1 ;;
        pacman) as_root pacman -S --noconfirm --needed "$pkg" || return 1 ;;
    esac

    echo "  ✅ [$label] Installed"
}

# Merges objects recursively (dotfiles wins on conflict) and unions arrays.
# shellcheck disable=SC2016
JQ_DEEPMERGE='
    def deepmerge($a; $b):
        if ($a | type) == "object" and ($b | type) == "object" then
            reduce ($b | keys_unsorted[]) as $key (
                $a;
                . + { ($key): deepmerge($a[$key]; $b[$key]) }
            )
        elif ($a | type) == "array" and ($b | type) == "array" then
            ($a + $b | unique)
        elif $b == null then $a
        else $b
        end;
'

# Prints the JSONC file $1 as strict JSON for jq: drops // and /* */ comments
# and trailing commas, which VS Code's settings.json allows. Text inside
# strings is left alone. Plain POSIX awk, so it works with mawk too.
jsonc_to_json() {
    awk '
        BEGIN { buf = ""; instr = 0; esc = 0; block = 0; comma = 0 }
        {
            n = length($0)
            for (i = 1; i <= n; i++) {
                c = substr($0, i, 1)
                d = substr($0, i + 1, 1)
                if (block) {
                    if (c == "*" && d == "/") { block = 0; i++ }
                    continue
                }
                if (instr) {
                    buf = buf c
                    if (esc) esc = 0
                    else if (c == "\\") esc = 1
                    else if (c == "\"") instr = 0
                    continue
                }
                if (c == "/" && d == "/") break
                if (c == "/" && d == "*") { block = 1; i++; continue }
                if (c == " " || c == "\t" || c == "\r") { buf = buf c; continue }
                # A comma followed only by whitespace or comments, then } or ],
                # is a trailing comma: cut it out of the buffer.
                if (comma && (c == "}" || c == "]"))
                    buf = substr(buf, 1, comma - 1) substr(buf, comma + 1)
                comma = 0
                if (c == ",") comma = length(buf) + 1
                if (c == "\"") instr = 1
                buf = buf c
            }
            buf = buf "\n"
        }
        END { printf "%s", buf }
    ' "$1"
}

# -----------------------------------------------------------------------------
# Zsh setup
# -----------------------------------------------------------------------------

section_zsh() {
    echo ""
    echo "🐚 Zsh setup"

    # Skip only when fish is the login shell: a container may install fish
    # alongside zsh for testing, and zsh still needs setting up there.
    # macOS has no getent, so fall back to $SHELL.
    local login_shell
    login_shell="$(getent passwd "$USER" 2>/dev/null | cut -d: -f7)"
    login_shell="${login_shell:-${SHELL:-}}"
    if [[ "${login_shell##*/}" == "fish" ]]; then
        echo "  ⏩ [zsh] Fish is the login shell ($login_shell); skipping zsh install and default-shell check"
        return
    fi

    if command -v zsh >/dev/null 2>&1; then
        echo "  ✅ [zsh] Already installed: $(zsh --version)"
    else
        echo "  ...[zsh] Not found"
        install_package "zsh" zsh || return 0
        if dry_run; then
            would "shell" "then make zsh the default login shell, if it isn't already"
            return 0
        fi
    fi

    echo ""
    echo "🔄 Checking default login shell"

    local ZSH_PATH
    ZSH_PATH="$(command -v zsh || true)"

    if [[ -n "$ZSH_PATH" ]]; then
        echo "  ...[shell] Found at $ZSH_PATH"

        if [[ -f /etc/shells ]] && ! grep -qx "$ZSH_PATH" /etc/shells && can_root; then
            if dry_run; then
                would "shell" "add $ZSH_PATH to /etc/shells (as root)"
            else
                echo "  ...[shell] Adding Zsh to /etc/shells"
                echo "$ZSH_PATH" | as_root tee -a /etc/shells >/dev/null
            fi
        fi

        if [[ -n "${container:-}" ]] || grep -qE 'docker|lxc|container' /proc/1/cgroup 2>/dev/null; then
            echo "  🐳 [container] Detected container environment"
            echo "  ...[container] Skipping chsh (not appropriate in containers)"
            echo "  ...[container] Use container config to set shell if needed"
        else
            local CURRENT_LOGIN_SHELL RESOLVED_CURRENT RESOLVED_ZSH
            CURRENT_LOGIN_SHELL="$(getent passwd "$USER" | cut -d: -f7)"

            RESOLVED_CURRENT="$(readlink -f "$CURRENT_LOGIN_SHELL" 2>/dev/null || echo "$CURRENT_LOGIN_SHELL")"
            RESOLVED_ZSH="$(readlink -f "$ZSH_PATH" 2>/dev/null || echo "$ZSH_PATH")"

            echo "  ...[shell] Current login shell: $CURRENT_LOGIN_SHELL (resolved: $RESOLVED_CURRENT)"
            echo "  ...[shell] Desired shell: $ZSH_PATH (resolved: $RESOLVED_ZSH)"

            if [[ "$RESOLVED_CURRENT" == "$RESOLVED_ZSH" ]]; then
                echo "  ✅ [shell] Zsh already set as default"
            elif ! can_root; then
                # Unprivileged chsh prompts for the account password, so it waits
                # for --sudo like every other interactive step.
                echo "  ❗ [shell] Changing the login shell needs root; $ROOT_HINT"
                echo "  👉 [shell] Or run: chsh -s $ZSH_PATH"
            elif dry_run; then
                would "shell" "make $ZSH_PATH the login shell for $USER (chsh, as root)"
            else
                echo "  ...[shell] Updating default shell to Zsh"

                if [[ -f /etc/shells ]]; then
                    if ! grep -qx "$ZSH_PATH" /etc/shells; then
                        echo "  ...[shell] Registering zsh in /etc/shells"
                        echo "$ZSH_PATH" | as_root tee -a /etc/shells >/dev/null
                    fi
                fi

                if as_root chsh -s "$ZSH_PATH" "$USER"; then
                    echo "  ...[shell] Post-change shell: $(getent passwd "$USER" | cut -d: -f7)"
                    # chsh only affects new logins. WSL keeps the distro (and any VS Code
                    # server) running with the old $SHELL until it's restarted.
                    if [[ -n "${WSL_DISTRO_NAME:-}" ]]; then
                        echo "  👉 [shell] Restart WSL to pick it up: wsl.exe --terminate $WSL_DISTRO_NAME"
                    else
                        echo "  👉 [shell] Log out and back in to pick it up"
                    fi
                else
                    echo "  ❗ [shell] chsh failed"
                    echo "  👉 [shell] Run: chsh -s $ZSH_PATH"
                fi
            fi
        fi
    else
        echo "  ❌ [shell] Installation failed or binary not found"
    fi
}

section_zsh || echo "  ❗ [zsh] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# User scripts (~/.local/bin)
# -----------------------------------------------------------------------------

# Puts $line in $file for $shell (if installed) above the Starship init line,
# which looks for starship in ~/.local/bin and silently skips it otherwise. A
# new line goes at the top of the file; one an earlier run appended below the
# init line is moved to the top.
path_line_first() {
    local shell="$1" line="$2" file="$3" shown line_no init_no tmp
    command -v "$shell" >/dev/null 2>&1 || return 0
    shown="~${file#"$HOME"}"
    line_no="$(grep -nxF -m1 -- "$line" "$file" 2>/dev/null | cut -d: -f1 || true)"
    init_no="$(grep -n -m1 'starship init' "$file" 2>/dev/null | cut -d: -f1 || true)"

    if [[ -n "$line_no" && ( -z "$init_no" || "$line_no" -lt "$init_no" ) ]]; then
        echo "  ✅ [bin] Already configured for $shell ($shown)"
        return 0
    fi
    if dry_run; then
        if [[ -n "$line_no" ]]; then
            would "bin" "move to the top of $shown, above the Starship init line: $line"
        else
            would "bin" "add to the top of $shown: $line"
        fi
        return 0
    fi

    mkdir -p "$(dirname "$file")"
    touch "$file"
    tmp="$(mktemp)"
    # cat > keeps the file itself (and any link to it) rather than replacing it.
    if { printf '%s\n' "$line"; grep -vxF -- "$line" "$file" || true; } > "$tmp" \
        && cat "$tmp" > "$file"; then
        if [[ -n "$line_no" ]]; then
            echo "  ✅ [bin] Moved to the top of $shown, above the Starship init line ($shell)"
        else
            echo "  ✅ [bin] Configured for $shell ($shown)"
        fi
    else
        echo "  ❗ [bin] Failed to update $shown"
    fi
    rm -f "$tmp"
}

section_local_bin() {
    echo ""
    echo "📜 User scripts"

    local SOURCE_BIN_DIR TARGET_BIN_DIR
    SOURCE_BIN_DIR="$DOTFILES_DIR/.local/bin"
    TARGET_BIN_DIR="$HOME/.local/bin"

    if [[ ! -d "$SOURCE_BIN_DIR" ]]; then
        echo "  ❗ [bin] Missing source dir: $SOURCE_BIN_DIR; skipping"
        return
    fi

    local script name target
    for script in "$SOURCE_BIN_DIR"/*; do
        [[ -f "$script" ]] || continue
        name="$(basename "$script")"
        target="$TARGET_BIN_DIR/$name"
        if [[ ! -x "$script" ]]; then
            if dry_run; then would "bin" "make $script executable"; else chmod +x "$script"; fi
        fi
        symlink "bin" "$script" "$target" "  ✅ [bin] Linked $target"
    done

    # Ubuntu's ~/.profile adds ~/.local/bin only if it existed at login, and zsh
    # and fish never read ~/.profile at all. This section runs after the zsh
    # one, so a zsh it has just installed is configured too.
    # shellcheck disable=SC2016
    path_line_first bash 'export PATH="$HOME/.local/bin:$PATH"' "$HOME/.bashrc"
    # shellcheck disable=SC2016
    path_line_first zsh 'export PATH="$HOME/.local/bin:$PATH"' "$HOME/.zshrc"
    # shellcheck disable=SC2016
    path_line_first fish 'fish_add_path -g $HOME/.local/bin' "$HOME/.config/fish/config.fish"

    case ":$PATH:" in
        *":$TARGET_BIN_DIR:"*) ;;
        *) export PATH="$TARGET_BIN_DIR:$PATH" ;;
    esac
}

section_local_bin || echo "  ❗ [bin] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# GitHub CLI (gh)
# -----------------------------------------------------------------------------

section_gh() {
    echo ""
    echo "🐙 GitHub CLI (gh)"

    install_gh() {
        dry_run || echo "  ...[gh] Attempting installation"

        local manager
        if command -v brew >/dev/null 2>&1; then
            manager=Homebrew
        elif ! can_root; then
            echo "  ❗ [gh] Installing needs root; $ROOT_HINT"
            return 1
        elif command -v apt-get >/dev/null 2>&1; then
            manager="apt-get, after adding GitHub's apt repository"
        elif command -v dnf >/dev/null 2>&1; then
            manager=dnf
        elif command -v yum >/dev/null 2>&1; then
            manager=yum
        elif command -v pacman >/dev/null 2>&1; then
            manager=pacman
        fi
        if dry_run && [[ -n "${manager:-}" ]]; then
            would "gh" "install gh with $manager"
            return 0
        fi

        if command -v brew >/dev/null 2>&1; then
            echo "  ...[gh] Using Homebrew"
            brew install gh

        elif command -v apt-get >/dev/null 2>&1; then
            # gh is absent from (or badly outdated in) default apt repos on many
            # Debian/Ubuntu releases, so wire up the official repo per GitHub's docs:
            # https://github.com/cli/cli/blob/trunk/docs/install_linux.md#debian
            echo "  ...[gh] Using apt-get (adding official GitHub CLI repo)"
            as_root mkdir -p -m 755 /etc/apt/keyrings
            curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
                | as_root tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
            as_root chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
            as_root mkdir -p -m 755 /etc/apt/sources.list.d
            # This is a flat repo (no release codename in the path) — a prior
            # version of this script pointed at .../packages/stable/deb/<codename>,
            # which doesn't exist and 404s.
            echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
                | as_root tee /etc/apt/sources.list.d/github-cli.list >/dev/null
            as_root apt-get update -q
            as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -q gh

        elif command -v dnf >/dev/null 2>&1; then
            echo "  ...[gh] Using dnf"
            as_root dnf install -y gh

        elif command -v yum >/dev/null 2>&1; then
            echo "  ...[gh] Using yum"
            as_root yum install -y gh

        elif command -v pacman >/dev/null 2>&1; then
            echo "  ...[gh] Using pacman"
            as_root pacman -S --noconfirm --needed github-cli

        else
            echo "  ❌ [gh] No supported package manager found"
            return 1
        fi

        echo "  ✅ [gh] Installed"
    }

    if command -v gh >/dev/null 2>&1; then
        echo "  ✅ [gh] Already installed: $(gh --version | head -1)"
    else
        echo "  ...[gh] Not found"
        install_gh
    fi

    if command -v gh >/dev/null 2>&1; then
        if gh auth status >/dev/null 2>&1; then
            echo "  ✅ [gh] Authenticated"
        else
            echo "  ❗ [gh] Not authenticated"
            echo "  👉 [gh] Run: gh auth login"
            return
        fi

        # In a VS Code devcontainer git already uses the credential helper VS
        # Code forwards from the host, and the ~/.local/bin/gh wrapper borrows
        # its token from that helper. setup-git would replace it for github.com
        # with the real gh, which stores no token in the container, leaving
        # both git and gh without credentials.
        if [[ "${REMOTE_CONTAINERS:-}" == "true" ]]; then
            echo "  ⏩ [gh] Devcontainer detected; keeping VS Code's forwarded git credential helper"
        elif dry_run; then
            would "gh" "make gh git's credential helper for GitHub (gh auth setup-git)"
        else
            echo "  ...[gh] Wiring git credential helper via gh auth setup-git"
            gh auth setup-git || echo "  ❗ [gh] Failed to configure git credential helper"
        fi
    fi
}

section_gh || echo "  ❗ [gh] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# ShellCheck
# -----------------------------------------------------------------------------

section_shellcheck() {
    echo ""
    echo "🔍 ShellCheck"

    if command -v shellcheck >/dev/null 2>&1; then
        echo "  ✅ [shellcheck] Already installed: $(shellcheck --version | sed -n 's/^version: //p')"
        return
    fi

    echo "  ...[shellcheck] Not found"
    # Fedora and EPEL package it under its upstream capitalisation
    install_package "shellcheck" shellcheck ShellCheck || return 0
}

section_shellcheck || echo "  ❗ [shellcheck] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# jq (used below to merge JSON configs, and by the Claude Code statusline)
# -----------------------------------------------------------------------------

section_jq() {
    echo ""
    echo "🧰 jq"

    if command -v jq >/dev/null 2>&1; then
        echo "  ✅ [jq] Already installed: $(jq --version)"
        return
    fi

    echo "  ...[jq] Not found"
    install_package "jq" jq || return 0
}

section_jq || echo "  ❗ [jq] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Starship
# -----------------------------------------------------------------------------

# shellcheck disable=SC2016  # rc-file lines are single-quoted on purpose
section_starship() {
    echo ""
    echo "🔧 Starship configuration"

    if ! command -v starship >/dev/null 2>&1 && dry_run; then
        if command -v brew >/dev/null 2>&1; then
            would "starship" "install Starship with Homebrew"
        elif command -v curl >/dev/null 2>&1; then
            would "starship" "install Starship to $HOME/.local/bin with the official installer"
        fi
    elif ! command -v starship >/dev/null 2>&1; then
        echo "  ...[starship] Not found; attempting installation"
        if command -v brew >/dev/null 2>&1; then
            echo "  ...[starship] Using Homebrew"
            brew install starship || true
        elif command -v curl >/dev/null 2>&1; then
            # Installing into ~/.local/bin (already on PATH) needs no root. The
            # installer ends with manual steps for every shell, which this
            # section does itself below, so only show its output on failure.
            echo "  ...[starship] Using the official installer"
            mkdir -p "$HOME/.local/bin"
            local INSTALL_LOG
            if INSTALL_LOG="$(curl -fsSL https://starship.rs/install.sh | sh -s -- --yes --bin-dir "$HOME/.local/bin" 2>&1)"; then
                echo "  ✅ [starship] Installed to $HOME/.local/bin"
            else
                echo "$INSTALL_LOG"
                echo "  ❗ [starship] Official installer failed"
            fi
        fi
    fi

    # A dry run carries on, to show the shell and config changes as well.
    if ! command -v starship >/dev/null 2>&1 && ! dry_run; then
        echo "  ❗ [starship] Not installed"
        return
    fi

    # Single quotes are intentional: write the literal init line into each rc
    # file so it runs at every shell startup, not at install time. Each line
    # checks for starship itself, so an rc file synced to (or kept on) a
    # machine without it starts cleanly.
    local bash_init='command -v starship >/dev/null 2>&1 && eval "$(starship init bash)"'
    local zsh_init='command -v starship >/dev/null 2>&1 && eval "$(starship init zsh)"'
    local fish_init='type -q starship; and starship init fish | source'

    # Upgrade the unguarded lines earlier versions wrote, in place, so they
    # stay ahead of the transient snippets that depend on them.
    replace_line_if_present "starship" 'eval "$(starship init bash)"' "$bash_init" ~/.bashrc
    replace_line_if_present "starship" 'eval "$(starship init zsh)"' "$zsh_init" ~/.zshrc
    replace_line_if_present "starship" 'starship init fish | source' "$fish_init" ~/.config/fish/config.fish

    configure_for_installed_shells "starship" "$bash_init" "$zsh_init" "$fish_init"

    # Appended after the init lines above, which these snippets depend on.
    configure_for_installed_shells "starship transient prompt" \
        "" \
        "source \"$DOTFILES_DIR/.config/starship/transient.zsh\"" \
        "source \"$DOTFILES_DIR/.config/starship/transient.fish\""

    # Starship config
    local SOURCE_STARSHIP_CONFIG TARGET_STARSHIP_CONFIG
    SOURCE_STARSHIP_CONFIG="$DOTFILES_DIR/.config/starship/starship.toml"
    TARGET_STARSHIP_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml"

    if [[ ! -f "$SOURCE_STARSHIP_CONFIG" ]]; then
        echo "  ❗ [starship] Missing source config: $SOURCE_STARSHIP_CONFIG; skipping"
    else
        symlink "starship" "$SOURCE_STARSHIP_CONFIG" "$TARGET_STARSHIP_CONFIG" \
            "  ✅ [starship] Config linked to $TARGET_STARSHIP_CONFIG"
    fi
}

section_starship || echo "  ❗ [starship] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# eza (ls replacement with icons)
# -----------------------------------------------------------------------------

section_eza() {
    echo ""
    echo "📂 eza"

    if command -v eza >/dev/null 2>&1; then
        echo "  ✅ [eza] Already installed: $(eza --version | sed -n 's/^\(v[0-9.]*\).*/\1/p')"
    else
        echo "  ...[eza] Not found"
        # Skip the aliases unless eza is really there, so ls stays untouched.
        install_package "eza" eza || return 0
        if ! command -v eza >/dev/null 2>&1 && ! dry_run; then
            echo "  ❗ [eza] Not on PATH after install; skipping aliases"
            return 0
        fi
    fi

    configure_for_installed_shells "eza aliases" \
        "source \"$DOTFILES_DIR/.config/eza/aliases.sh\"" \
        "source \"$DOTFILES_DIR/.config/eza/aliases.sh\"" \
        "source \"$DOTFILES_DIR/.config/eza/aliases.fish\""
}

section_eza || echo "  ❗ [eza] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Nerd Font (icons for Starship, eza and Terminal-Icons)
# -----------------------------------------------------------------------------

NERD_FONT_FAMILY="FiraCode Nerd Font"  # matches .config/ghostty/config.ghostty

section_nerd_font() {
    echo ""
    echo "🔤 Nerd Font"

    # Glyphs are drawn by the terminal, which runs on the host, so a font
    # installed inside a container or WSL is never used.
    local where=""
    if [[ "${REMOTE_CONTAINERS:-}" == "true" || "${CODESPACES:-}" == "true" \
        || -f /.dockerenv || -f /run/.containerenv ]]; then
        where="a container"
    elif [[ -n "${WSL_DISTRO_NAME:-}" || -e /proc/sys/fs/binfmt_misc/WSLInterop ]]; then
        where="WSL"
    fi
    if [[ -n "$where" ]]; then
        echo "  ⏩ [font] Inside $where; the font must be installed on the host machine instead"
        echo "  👉 [font] Install $NERD_FONT_FAMILY from https://www.nerdfonts.com/font-downloads"
        echo "  👉 [font] (on Windows, install.ps1 from a Windows clone does it without admin), then select it"
        echo "            in your terminal and VS Code's terminal.integrated.fontFamily"
        return
    fi

    if [[ "$(uname -s)" == "Darwin" ]]; then
        if ! command -v brew >/dev/null 2>&1; then
            echo "  ❗ [font] Homebrew not found; install $NERD_FONT_FAMILY from https://www.nerdfonts.com/font-downloads"
        elif brew list --cask font-fira-code-nerd-font >/dev/null 2>&1; then
            echo "  ✅ [font] $NERD_FONT_FAMILY already installed"
        elif dry_run; then
            would "font" "install $NERD_FONT_FAMILY with Homebrew (font-fira-code-nerd-font)"
        else
            brew install --cask font-fira-code-nerd-font || return 1
            echo "  ✅ [font] $NERD_FONT_FAMILY installed"
        fi
        return
    fi

    if ! command -v fc-list >/dev/null 2>&1; then
        echo "  ⏩ [font] No fontconfig, so likely headless; skipping"
        return
    fi
    # Not grep -q: exiting at the first match kills fc-list with SIGPIPE, and
    # pipefail then fails the check even though the font is there.
    if fc-list : family | grep -iF "$NERD_FONT_FAMILY" >/dev/null; then
        echo "  ✅ [font] $NERD_FONT_FAMILY already installed"
        return
    fi

    local font_dir="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/NerdFonts/FiraCode"
    if dry_run; then
        if command -v pacman >/dev/null 2>&1 && can_root; then
            would "font" "install $NERD_FONT_FAMILY with pacman (ttf-firacode-nerd)"
        else
            would "font" "download $NERD_FONT_FAMILY to $font_dir"
        fi
        return 0
    fi

    if command -v pacman >/dev/null 2>&1 && can_root; then
        echo "  ...[font] Installing with pacman"
        if as_root pacman -S --noconfirm --needed ttf-firacode-nerd; then
            echo "  ✅ [font] $NERD_FONT_FAMILY installed"
            return
        fi
        echo "  ❗ [font] pacman failed; falling back to a per-user install"
    fi

    # Per-user install from the upstream release: needs no root and works on
    # any distro, including those that don't package Nerd Fonts.
    local url="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/FiraCode.tar.xz"
    local tmp
    tmp="$(mktemp -d)"
    echo "  ...[font] Downloading to $font_dir"
    if curl -fsSL "$url" -o "$tmp/FiraCode.tar.xz" \
        && mkdir -p "$font_dir" \
        && tar -xJf "$tmp/FiraCode.tar.xz" -C "$font_dir"; then
        rm -rf "$tmp"
        fc-cache -f "$font_dir" >/dev/null 2>&1 || true
        echo "  ✅ [font] $NERD_FONT_FAMILY installed to $font_dir"
    else
        rm -rf "$tmp"
        echo "  ❗ [font] Download failed; install $NERD_FONT_FAMILY from https://www.nerdfonts.com/font-downloads"
        return 1
    fi
}

section_nerd_font || echo "  ❗ [font] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# OpenCode config
# -----------------------------------------------------------------------------

section_opencode() {
    echo ""
    echo "🔨 OpenCode configuration"

    if ! command -v opencode >/dev/null 2>&1; then
        echo "  ⏩ [opencode] Not installed; skipping"
    else
        echo "  ...[opencode] Detected"

        local SOURCE_CONFIG TARGET_DIR TARGET_CONFIG
        SOURCE_CONFIG="$DOTFILES_DIR/.config/opencode/opencode.json"
        TARGET_DIR="$HOME/.config/opencode"
        TARGET_CONFIG="$TARGET_DIR/opencode.json"

        if [[ ! -f "$SOURCE_CONFIG" ]]; then
            echo "  ❗ [opencode] Missing source config: $SOURCE_CONFIG"
            echo "  ...[opencode] Skipping hydration"
        elif [[ -f "$TARGET_CONFIG" ]]; then
            echo "  ✅ [opencode] Config already exists; skipping (delete to re-hydrate)"
        elif dry_run; then
            if [[ -n "${OLLAMA_BASE_URL:-}" ]]; then
                would "opencode" "write $TARGET_CONFIG from the dotfiles config, with baseURL $OLLAMA_BASE_URL"
            else
                would "opencode" "copy the dotfiles config to $TARGET_CONFIG"
            fi
        else
            mkdir -p "$TARGET_DIR"

            local OLLAMA_BASE_URL
            OLLAMA_BASE_URL="${OLLAMA_BASE_URL:-}"

            if [[ -n "$OLLAMA_BASE_URL" ]]; then
                echo "  ...[opencode] OLLAMA_BASE_URL=$OLLAMA_BASE_URL"

                if ! command -v jq >/dev/null 2>&1; then
                    echo "  ❗ [opencode] jq not installed; cannot apply baseURL override"
                    echo "  ...[opencode] Copying default config without URL override"
                    cp "$SOURCE_CONFIG" "$TARGET_CONFIG"
                else
                    echo "  ...[opencode] Applying baseURL override with jq"
                    if jq ".provider.ollama.options.baseURL = \"${OLLAMA_BASE_URL}\"" \
                        "$SOURCE_CONFIG" > "$TARGET_CONFIG.tmp" \
                        && mv "$TARGET_CONFIG.tmp" "$TARGET_CONFIG"; then
                        echo "  ...[opencode] baseURL override applied"
                    else
                        echo "  ❗ [opencode] jq failed; copying default config"
                        cp "$SOURCE_CONFIG" "$TARGET_CONFIG"
                        rm -f "$TARGET_CONFIG.tmp"
                    fi
                fi
            else
                echo "  ...[opencode] OLLAMA_BASE_URL not set; copying default config"
                cp "$SOURCE_CONFIG" "$TARGET_CONFIG"
            fi

            chmod 644 "$TARGET_CONFIG" 2>/dev/null || true
            echo "  ✅ [opencode] Config written"
        fi
    fi
}

section_opencode || echo "  ❗ [opencode] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# VS Code user settings
# -----------------------------------------------------------------------------

section_vscode() {
    echo ""
    echo "💻 VS Code configuration"

    # Identify if VS Code is installed by checking for the `code` CLI
    if ! command -v code >/dev/null 2>&1; then
        echo "  ⏩ [vscode] Not installed; skipping"
    else
        echo "  ...[vscode] Detected: $(code --version 2>/dev/null | head -1)"

        local SOURCE_VSCODE_SETTINGS
        SOURCE_VSCODE_SETTINGS="$DOTFILES_DIR/.config/.vscode/user.settings.json"

        if [[ ! -f "$SOURCE_VSCODE_SETTINGS" ]]; then
            echo "  ❗ [vscode] Missing source settings: $SOURCE_VSCODE_SETTINGS"
            echo "  ...[vscode] Skipping configuration"
        else
            # Resolve the OS-specific path to the VS Code user settings file
            local VSCODE_USER_SETTINGS
            case "$(uname -s)" in
                Darwin)
                    VSCODE_USER_SETTINGS="$HOME/Library/Application Support/Code/User/settings.json"
                    ;;
                Linux)
                    VSCODE_USER_SETTINGS="$HOME/.config/Code/User/settings.json"
                    ;;
                *)
                    echo "  ❗ [vscode] Unsupported OS: $(uname -s); cannot determine settings path"
                    VSCODE_USER_SETTINGS=""
                    ;;
            esac

            if [[ -z "$VSCODE_USER_SETTINGS" ]]; then
                echo "  ...[vscode] Skipping configuration"
            elif [[ ! -f "$VSCODE_USER_SETTINGS" ]]; then
                # No existing settings file — copy dotfiles settings directly
                if dry_run; then
                    would "vscode" "copy the dotfiles settings to $VSCODE_USER_SETTINGS"
                else
                    echo "  ...[vscode] No existing settings found; copying dotfiles settings"
                    mkdir -p "$(dirname "$VSCODE_USER_SETTINGS")"
                    cp "$SOURCE_VSCODE_SETTINGS" "$VSCODE_USER_SETTINGS"
                    echo "  ✅ [vscode] Settings applied"
                fi
            else
                echo "  ...[vscode] Existing settings found at: $VSCODE_USER_SETTINGS"
                echo "  ...[vscode] Merging dotfiles settings into user settings"

                # jq is required to deep-merge the two JSON settings files
                if ! command -v jq >/dev/null 2>&1; then
                    echo "  ❗ [vscode] jq not installed; cannot merge settings"
                    echo "  ...[vscode] Skipping (install jq and re-run to apply)"
                else
                    # VS Code's settings.json is JSONC; jq only reads strict JSON.
                    local MERGED BACKUP
                    MERGED=$(jq -s "$JQ_DEEPMERGE deepmerge(.[0]; .[1])" \
                        <(jsonc_to_json "$VSCODE_USER_SETTINGS") "$SOURCE_VSCODE_SETTINGS") || {
                        echo "  ❗ [vscode] Couldn't parse $VSCODE_USER_SETTINGS, even allowing comments and trailing commas; skipping"
                        MERGED=""
                    }

                    if [[ -n "$MERGED" ]]; then
                        # The merged file is strict JSON, so keep the original
                        # when that loses its comments or trailing commas.
                        if ! jq empty "$VSCODE_USER_SETTINGS" >/dev/null 2>&1 && dry_run; then
                            would "vscode" "back up $VSCODE_USER_SETTINGS to $VSCODE_USER_SETTINGS.bak.<timestamp> (it has comments or trailing commas, which merging removes)"
                        elif ! jq empty "$VSCODE_USER_SETTINGS" >/dev/null 2>&1; then
                            BACKUP="$VSCODE_USER_SETTINGS.bak.$(date +%Y%m%d%H%M%S)"
                            # The section runs under ||, so set -e is off here.
                            if ! cp "$VSCODE_USER_SETTINGS" "$BACKUP"; then
                                echo "  ❗ [vscode] Couldn't back up $VSCODE_USER_SETTINGS; skipping the merge so its comments aren't lost"
                                return 0
                            fi
                            echo "  ...[vscode] Settings had comments or trailing commas, which merging removes; saved the original to $BACKUP"
                        fi
                        write_atomic "vscode" "$MERGED" "$VSCODE_USER_SETTINGS" \
                            "  ✅ [vscode] Settings merged" \
                            "  ❗ [vscode] Failed to write merged settings"
                    fi
                fi
            fi
        fi
    fi
}

section_vscode || echo "  ❗ [vscode] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Ghostty terminal config
# -----------------------------------------------------------------------------

section_ghostty() {
    echo ""
    echo "👻 Ghostty configuration"

    local SOURCE_GHOSTTY_CONFIG
    SOURCE_GHOSTTY_CONFIG="$DOTFILES_DIR/.config/ghostty/config.ghostty"

    # shellcheck disable=SC2016
    configure_for_installed_shells "ghostty" \
        'export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"' \
        'export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"' \
        'set -q XDG_CONFIG_HOME; or set -gx XDG_CONFIG_HOME $HOME/.config'

    link_config "ghostty" "$SOURCE_GHOSTTY_CONFIG" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/ghostty/config.ghostty"
}

section_ghostty || echo "  ❗ [ghostty] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# fastfetch config (CachyOS's fish greeting runs fastfetch)
# -----------------------------------------------------------------------------

section_fastfetch() {
    echo ""
    echo "📊 fastfetch configuration"

    link_config "fastfetch" "$DOTFILES_DIR/.config/fastfetch/config.jsonc" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/fastfetch/config.jsonc"
}

section_fastfetch || echo "  ❗ [fastfetch] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Docker Sandboxes (sbx) defaults
# -----------------------------------------------------------------------------

section_sbx() {
    echo ""
    echo "📦 Docker Sandboxes (sbx) defaults"

    # Only where sbx runs: the host. Inside a sandbox there's no sbx to read it.
    if ! command -v sbx >/dev/null 2>&1; then
        echo "  ⏩ [sbx] sbx isn't installed; skipping"
        return
    fi

    local SOURCE_SBX_DIR
    SOURCE_SBX_DIR="$DOTFILES_DIR/.config/sbx"

    link_config "sbx" "$SOURCE_SBX_DIR/sbxenv.yaml" "$HOME/.sbxenv.yaml"

    # sbx resolves the env file's ${{ env.fileDir }} to the link's folder ($HOME),
    # not this repo, so the kit it names has to be reachable from there too.
    if [[ ! -d "$SOURCE_SBX_DIR/kits/dotfiles" ]]; then
        echo "  ❗ [sbx] Missing source dir: $SOURCE_SBX_DIR/kits/dotfiles; skipping"
    elif [[ "$(readlink -f "$HOME/.config/sbx/kits/dotfiles")" == "$(readlink -f "$SOURCE_SBX_DIR/kits/dotfiles")" ]]; then
        echo "  ✅ [sbx] Kit already linked at $HOME/.config/sbx/kits/dotfiles"
    else
        symlink "sbx" "$SOURCE_SBX_DIR/kits/dotfiles" "$HOME/.config/sbx/kits/dotfiles" \
            "  ✅ [sbx] Linked the dotfiles kit to $HOME/.config/sbx/kits/dotfiles" -sfn
    fi

    # Parent of the per-project folders ~/.sbxenv.yaml mounts for Claude Code
    # transcripts. Owner-only: transcripts can hold anything a session saw.
    local SESSIONS_DIR="$HOME/.local/share/sbx-claude"
    if [[ -d "$SESSIONS_DIR" ]]; then
        echo "  ✅ [sbx] Transcripts folder already exists at $SESSIONS_DIR"
    elif dry_run; then
        would "sbx" "create $SESSIONS_DIR (mode 700) for Claude Code transcripts"
    elif mkdir -p "$(dirname "$SESSIONS_DIR")" && mkdir -m 700 "$SESSIONS_DIR"; then
        echo "  ✅ [sbx] Created $SESSIONS_DIR for Claude Code transcripts"
    else
        echo "  ❗ [sbx] Failed to create $SESSIONS_DIR"
    fi
}

section_sbx || echo "  ❗ [sbx] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Global Git attributes
# -----------------------------------------------------------------------------

section_git_attrs() {
    echo ""
    echo "🔗 Global Git attributes"

    local SOURCE_GIT_ATTRS TARGET_GIT_ATTRS
    SOURCE_GIT_ATTRS="$DOTFILES_DIR/.config/git/attributes"
    TARGET_GIT_ATTRS="$HOME/.config/git/attributes"

    if [[ ! -f "$SOURCE_GIT_ATTRS" ]]; then
        echo "  ❗ [git] Missing source: $SOURCE_GIT_ATTRS; skipping"
    else
        # Symlink so future updates propagate automatically. ~/.config/git/attributes
        # is Git's default global attributes path (no `git config` needed).
        symlink "git" "$SOURCE_GIT_ATTRS" "$TARGET_GIT_ATTRS" "  ✅ [git] Linked $TARGET_GIT_ATTRS"
    fi
}

section_git_attrs || echo "  ❗ [git] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Git identity
# -----------------------------------------------------------------------------

section_git_identity() {
    echo ""
    echo "👤 Git identity"

    if ! command -v git >/dev/null 2>&1; then
        echo "  ⏩ [git] Not installed; skipping"
        return
    fi

    # Dev Containers copy the host's ~/.gitconfig in while this install is
    # still running, so checking here gives false alarms. The dotfiles
    # container checks in its postStartCommand instead, once the copy is done.
    if [[ "${REMOTE_CONTAINERS:-}" == "true" || "${CODESPACES:-}" == "true" ]]; then
        echo "  ⏩ [git] In a devcontainer; the host's identity is copied in after this runs, so it isn't checked here"
        return
    fi
    # The same in a Docker Sandbox: ~/.sbxenv.yaml copies it in from the host
    # once the sandbox is created. Older sbx releases set SANDBOX_VM_ID.
    if [[ -n "${SANDBOX_ID:-}${SANDBOX_VM_ID:-}" ]]; then
        echo "  ⏩ [git] In a Docker Sandbox; the host's identity is copied in after this runs, so it isn't checked here"
        return
    fi

    # Only warn: the identity is personal, so it isn't kept in the dotfiles.
    local key value missing=0
    for key in user.name user.email; do
        value="$(git config --get "$key" || true)"
        if [[ -n "$value" ]]; then
            echo "  ✅ [git] $key: $value"
        else
            echo "  ❗ [git] $key not set; commits will fail until it is"
            missing=1
        fi
    done

    if [[ "$missing" == 1 ]]; then
        echo "  👉 [git] Run: git config --global user.name \"Your Name\" && git config --global user.email \"you@example.com\""
    fi
}

section_git_identity || echo "  ❗ [git] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Git hooks for this repo
# -----------------------------------------------------------------------------

section_git_hooks() {
    echo ""
    echo "🪝 Git hooks for the dotfiles repo"

    if ! command -v git >/dev/null 2>&1; then
        echo "  ⏩ [hooks] git not installed; skipping"
        return
    fi
    if ! git -C "$DOTFILES_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "  ⏩ [hooks] $DOTFILES_DIR isn't a git clone; skipping"
        return
    fi

    # Check the effective setting, so hooks set globally (e.g. by a hooks
    # manager) are kept; write it repo-local, so other repos keep theirs.
    local CURRENT
    CURRENT="$(git -C "$DOTFILES_DIR" config --get core.hooksPath || true)"
    if [[ "$CURRENT" == ".githooks" ]]; then
        echo "  ✅ [hooks] Already enabled"
    elif [[ -n "$CURRENT" ]]; then
        echo "  ❗ [hooks] core.hooksPath is already $CURRENT; leaving it alone"
    elif dry_run; then
        would "hooks" "set core.hooksPath=.githooks in $DOTFILES_DIR, enabling the pre-commit and commit-msg hooks"
    else
        git -C "$DOTFILES_DIR" config --local core.hooksPath .githooks
        echo "  ✅ [hooks] Enabled pre-commit (lint, secret scan) and commit-msg (Conventional Commits)"
    fi

    # gitleaks powers the pre-commit secret scan: free, open source, and needs
    # no account or config. Containers only get the hint, since every create
    # re-runs this and the dotfiles are rarely committed from one.
    if command -v gitleaks >/dev/null 2>&1; then
        echo "  ✅ [hooks] gitleaks already installed: $(command -v gitleaks)"
    elif [[ "${REMOTE_CONTAINERS:-}" == "true" || "${CODESPACES:-}" == "true" ]]; then
        echo "  ⏩ [hooks] gitleaks not installed in this devcontainer; the secret scan is skipped here"
    else
        install_package "hooks" gitleaks ||
            echo "  👉 [hooks] Install gitleaks yourself to enable the secret scan: https://github.com/gitleaks/gitleaks#installing"
    fi
}

section_git_hooks || echo "  ❗ [hooks] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Claude Code install
# -----------------------------------------------------------------------------

section_claude_install() {
    echo ""
    echo "🤖 Claude Code install"

    if command -v claude >/dev/null 2>&1; then
        echo "  ✅ [claude] Already installed: $(claude --version)"
        return
    fi
    if ! command -v curl >/dev/null 2>&1; then
        echo "  ❗ [claude] curl not installed; skipping"
        return
    fi
    if dry_run; then
        would "claude" "install Claude Code to ~/.local/bin with the native installer (https://claude.ai/install.sh)"
        return
    fi

    echo "  ...[claude] Not found; running the native installer"
    curl -fsSL https://claude.ai/install.sh | bash

    # The installer puts claude in ~/.local/bin, which section_local_bin has
    # already added to PATH for this script and every installed shell.
    if command -v claude >/dev/null 2>&1; then
        echo "  ✅ [claude] Installed: $(claude --version)"
    else
        echo "  ❗ [claude] Installer finished but claude isn't on PATH"
    fi
}

section_claude_install || echo "  ❗ [claude] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Claude Code auto-update for npm installs in devcontainers
# -----------------------------------------------------------------------------

section_claude_update() {
    echo ""
    echo "🔄 Claude Code auto-update"

    # Only a global npm install needs this. The native installer (used above)
    # puts claude in ~/.local/bin, owned by the user, and it updates itself;
    # system packages are updated by their package manager.
    #
    # Devcontainer features run as root, so the Claude Code feature's global npm
    # install leaves the package root-owned and not group-writable, even though
    # the npm prefix around it belongs to the remote user. The auto-updater then
    # fails with "no write permission to npm prefix". Hand the package to the
    # remote user; the feature's cached image layer is left alone.
    if ! command -v claude >/dev/null 2>&1; then
        echo "  ⏩ [claude] Not installed; skipping"
        return
    fi

    local CLAUDE_PATH PACKAGE_DIR
    CLAUDE_PATH="$(readlink -f "$(command -v claude)")"
    if command -v npm >/dev/null 2>&1; then
        # Canonicalise to match CLAUDE_PATH, in case the npm prefix is a symlink.
        PACKAGE_DIR="$(readlink -f "$(npm root -g)")/@anthropic-ai"
    fi

    if [[ -z "${PACKAGE_DIR:-}" || "$CLAUDE_PATH" != "$PACKAGE_DIR/claude-code/"* ]]; then
        echo "  ✅ [claude] Not a global npm install ($CLAUDE_PATH); no fix needed"
    elif [[ "${REMOTE_CONTAINERS:-}" != "true" && "${CODESPACES:-}" != "true" ]]; then
        # Outside a container a root-owned npm prefix is a system choice, not
        # the feature's side effect, so leave it alone.
        echo "  ⏩ [claude] Global npm install outside a devcontainer; skipping"
    elif [[ -z "$(find "$PACKAGE_DIR" ! -user "$(id -u)" -print -quit)" ]]; then
        echo "  ✅ [claude] $PACKAGE_DIR already belongs to $(id -un)"
    elif ! can_root; then
        echo "  ❗ [claude] $PACKAGE_DIR isn't yours, so auto-update will fail; $ROOT_HINT"
    elif dry_run; then
        would "claude" "give $PACKAGE_DIR to $(id -un) (chown, as root), so Claude Code can update itself"
    else
        as_root chown -R "$(id -u):$(id -g)" "$PACKAGE_DIR"
        echo "  ✅ [claude] Gave $PACKAGE_DIR to $(id -un), so Claude Code can update itself"
    fi
}

section_claude_update || echo "  ❗ [claude] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Global Claude Code settings
# -----------------------------------------------------------------------------

section_claude_settings() {
    echo ""
    echo "🤖 Global Claude Code settings"

    # --- Personal CLAUDE.md (user-scoped memory) ---
    local SOURCE_CLAUDE_MD TARGET_CLAUDE_MD
    SOURCE_CLAUDE_MD="$DOTFILES_DIR/.config/claude/CLAUDE.md"
    TARGET_CLAUDE_MD="$HOME/.claude/CLAUDE.md"

    if [[ ! -f "$SOURCE_CLAUDE_MD" ]]; then
        echo "  ❗ [claude] Missing source: $SOURCE_CLAUDE_MD; skipping CLAUDE.md"
    else
        # Symlink — dotfiles fully owns this personal-prefs file.
        symlink "claude" "$SOURCE_CLAUDE_MD" "$TARGET_CLAUDE_MD" "  ✅ [claude] Linked $TARGET_CLAUDE_MD"
    fi

    # --- Statusline script (wired up by settings.json below) ---
    local SOURCE_STATUSLINE TARGET_STATUSLINE
    SOURCE_STATUSLINE="$DOTFILES_DIR/.config/claude/statusline-command.sh"
    TARGET_STATUSLINE="$HOME/.claude/statusline-command.sh"

    if [[ ! -f "$SOURCE_STATUSLINE" ]]; then
        echo "  ❗ [claude] Missing source: $SOURCE_STATUSLINE; skipping statusline"
    else
        # Symlink — dotfiles fully owns this script, as with CLAUDE.md above.
        symlink "claude" "$SOURCE_STATUSLINE" "$TARGET_STATUSLINE" "  ✅ [claude] Linked $TARGET_STATUSLINE"

        # The gate that long tasks run before starting a unit of work; it reads the
        # rate-limit cache the statusline writes on every refresh.
        if [[ -f "$DOTFILES_DIR/.config/claude/usage-gate.sh" ]]; then
            symlink "claude" "$DOTFILES_DIR/.config/claude/usage-gate.sh" "$HOME/.claude/usage-gate.sh" \
                "  ✅ [claude] Linked $HOME/.claude/usage-gate.sh"
        fi

        # The statusline renders nothing at all without jq; warn rather than let
        # it fail silently on every refresh.
        if ! command -v jq >/dev/null 2>&1; then
            echo "  ❗ [claude] jq not installed; the statusline will stay blank until it is"
        fi
    fi

    # --- Global settings.json (allowlist; merged to preserve existing) ---
    local SOURCE_CLAUDE_SETTINGS TARGET_CLAUDE_SETTINGS
    SOURCE_CLAUDE_SETTINGS="$DOTFILES_DIR/.config/claude/settings.json"
    TARGET_CLAUDE_SETTINGS="$HOME/.claude/settings.json"

    if [[ ! -f "$SOURCE_CLAUDE_SETTINGS" ]]; then
        echo "  ❗ [claude] Missing source: $SOURCE_CLAUDE_SETTINGS; skipping"
    elif [[ ! -f "$TARGET_CLAUDE_SETTINGS" ]] && dry_run; then
        would "claude" "copy the dotfiles settings to $TARGET_CLAUDE_SETTINGS"
    elif [[ ! -f "$TARGET_CLAUDE_SETTINGS" ]]; then
        echo "  ...[claude] No existing settings; copying dotfiles settings"
        mkdir -p "$(dirname "$TARGET_CLAUDE_SETTINGS")"
        cp "$SOURCE_CLAUDE_SETTINGS" "$TARGET_CLAUDE_SETTINGS"
        echo "  ✅ [claude] Settings applied"
    elif ! command -v jq >/dev/null 2>&1; then
        echo "  ❗ [claude] jq not installed; cannot merge into existing settings"
        echo "  ...[claude] Skipping (install jq and re-run to apply)"
    else
        echo "  ...[claude] Existing settings found; merging allowlist"
        # The permission mode is the environment's to choose (Docker
        # Sandboxes start Claude Code in bypassPermissions, say), so the
        # dotfiles' mode applies only where none is set yet.
        local MERGED KEEP_MODE
        # shellcheck disable=SC2016
        KEEP_MODE='.[0].permissions.defaultMode as $mode
            | deepmerge(.[0]; .[1])
            | if $mode then .permissions.defaultMode = $mode else . end'
        MERGED=$(jq -s "$JQ_DEEPMERGE $KEEP_MODE" \
            "$TARGET_CLAUDE_SETTINGS" "$SOURCE_CLAUDE_SETTINGS") || {
            echo "  ❗ [claude] jq merge failed; skipping"
            MERGED=""
        }

        if [[ -n "$MERGED" ]]; then
            write_atomic "claude" "$MERGED" "$TARGET_CLAUDE_SETTINGS" \
                "  ✅ [claude] Settings merged" \
                "  ❗ [claude] Failed to write merged settings"
        fi
    fi
}

section_claude_settings || echo "  ❗ [claude] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Claude Code token from the OS keyring
# -----------------------------------------------------------------------------

section_claude_token() {
    echo ""
    echo "🔑 Claude Code token"

    # Containers get the token only from the host (remoteEnv), and a keyring
    # reachable from one isn't where it should come from.
    if [[ "${REMOTE_CONTAINERS:-}" == "true" || "${CODESPACES:-}" == "true" \
        || -n "${container:-}" || -f /.dockerenv || -f /run/.containerenv ]]; then
        if [[ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]]; then
            echo "  ✅ [token] In a container; CLAUDE_CODE_OAUTH_TOKEN came from the host"
        else
            echo "  ⏩ [token] In a container and CLAUDE_CODE_OAUTH_TOKEN isn't set; set it up on the host (see the README), or run /login"
        fi
        return 0
    fi

    local store_hint lookup_ok=0
    if [[ "$(uname -s)" == "Darwin" ]]; then
        store_hint="security add-generic-password -U -a \"\$USER\" -s claude-code-oauth-token -w"
        security find-generic-password -s claude-code-oauth-token >/dev/null 2>&1 && lookup_ok=1
    else
        store_hint="secret-tool store --label='Claude Code OAuth token' service claude-code-oauth-token"
        if ! command -v secret-tool >/dev/null 2>&1; then
            echo "  ...[token] secret-tool not found"
            # Debian and Ubuntu split it out of the library package.
            local pkg=libsecret
            if ! command -v brew >/dev/null 2>&1 && command -v apt-get >/dev/null 2>&1; then
                pkg=libsecret-tools
            fi
            install_package "token" "$pkg" || true
        fi
        if ! command -v secret-tool >/dev/null 2>&1; then
            dry_run || echo "  ❗ [token] secret-tool unavailable; shells can't read the token from the keyring"
            lookup_ok=2
        elif [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
            echo "  ⏩ [token] No desktop session bus, so the keyring can't be checked from here"
            lookup_ok=2
        elif secret-tool lookup service claude-code-oauth-token >/dev/null 2>&1; then
            lookup_ok=1
        fi
    fi

    configure_for_installed_shells "token" \
        "source \"$DOTFILES_DIR/.config/claude/oauth-token.sh\"" \
        "source \"$DOTFILES_DIR/.config/claude/oauth-token.sh\"" \
        "source \"$DOTFILES_DIR/.config/claude/oauth-token.fish\""

    if [[ "$lookup_ok" == 1 ]]; then
        echo "  ✅ [token] Found in the keyring; new shells export CLAUDE_CODE_OAUTH_TOKEN"
    elif [[ "$lookup_ok" == 0 ]]; then
        echo "  👉 [token] Not in the keyring yet. Run \`claude setup-token\`, then store the token (it prompts, so it stays out of history):"
        echo "       $store_hint"
    fi
}

section_claude_token || echo "  ❗ [token] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Claude Code personal skills
# -----------------------------------------------------------------------------

section_claude_skills() {
    echo ""
    echo "🧩 Claude Code skills"

    local SOURCE_SKILLS_DIR TARGET_SKILLS_DIR
    SOURCE_SKILLS_DIR="$DOTFILES_DIR/.config/claude/skills"
    TARGET_SKILLS_DIR="$HOME/.claude/skills"

    if [[ ! -d "$SOURCE_SKILLS_DIR" ]]; then
        echo "  ❗ [skills] Missing source dir: $SOURCE_SKILLS_DIR; skipping"
    else
        # Symlink each skill subfolder individually rather than the whole skills
        # dir, since $TARGET_SKILLS_DIR may already contain skills from elsewhere.
        local skill_dir skill_name target
        for skill_dir in "$SOURCE_SKILLS_DIR"/*/; do
            [[ -d "$skill_dir" ]] || continue
            skill_name="$(basename "$skill_dir")"
            target="$TARGET_SKILLS_DIR/$skill_name"

            if [[ -d "$target" && ! -L "$target" ]]; then
                echo "  ❗ [skills] $skill_name already exists and isn't a symlink; skipping"
                continue
            fi

            # -n treats an existing symlink as the file to replace rather than
            # dereferencing it and dropping the new link inside the target dir.
            symlink "skills" "${skill_dir%/}" "$target" "  ✅ [skills] Linked $skill_name" -sfn
        done
    fi
}

section_claude_skills || echo "  ❗ [skills] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Language LSP plugins
# -----------------------------------------------------------------------------

section_lsp() {
    echo ""
    echo "🔌 Language LSP plugins"

    # The install script runs from the dotfiles dir, not the project repo.
    find_project_root() {
        local root
        if [[ -n "${CODESPACE_VSCODE_FOLDER:-}" ]]; then
            root="$CODESPACE_VSCODE_FOLDER"
        elif [[ -d /workspaces ]]; then
            local dir
            for dir in /workspaces/*/; do
                [[ "${dir%/}" == "$DOTFILES_DIR" ]] && continue
                if [[ -d "$dir/.git" ]]; then
                    root="${dir%/}"
                    break
                fi
            done
        fi
        root="${root:-$(pwd)}"
        echo "  ...[lsp] Project root: $root" >&2
        echo "$root"
    }

    detect_languages() {
        local root
        root="$(find_project_root)"

        if [[ -f "$root/.mise.toml" ]]; then
            echo "  ...[lsp] Deriving languages from .mise.toml" >&2
            grep -qE '^\s*python\s*=' "$root/.mise.toml" && echo python
            grep -qE '^\s*node\s*=' "$root/.mise.toml" && echo node
            grep -qE '^\s*rust\s*=' "$root/.mise.toml" && echo rust
            grep -qE '^\s*go\s*=' "$root/.mise.toml" && echo go
            return
        fi

        if [[ -f "$root/.tool-versions" ]]; then
            echo "  ...[lsp] Deriving languages from .tool-versions" >&2
            grep -qE '^python' "$root/.tool-versions" && echo python
            grep -qE '^node(js)?' "$root/.tool-versions" && echo node
            grep -qE '^rust' "$root/.tool-versions" && echo rust
            grep -qE '^(go|golang)' "$root/.tool-versions" && echo go
            return
        fi

        echo "  ...[lsp] No toolchain manifest; using language-file fallbacks" >&2
        if [[ -f "$root/pyproject.toml" ]] || [[ -f "$root/requirements.txt" ]] || [[ -f "$root/setup.py" ]]; then
            echo python
        fi
        [[ -f "$root/package.json" ]] && echo node
        [[ -f "$root/Cargo.toml" ]] && echo rust
        [[ -f "$root/go.mod" ]] && echo go
    }

    # Plugin registry: maps language → plugin name in the claude-plugins-official marketplace.
    # Extend here without touching detection logic.
    local -A CLAUDE_PLUGINS=(
        [python]="pyright-lsp"
        [node]="typescript-lsp"
        [rust]="rust-analyzer-lsp"
        [go]="gopls-lsp"
    )

    # LSP server configs for OpenCode, merged into opencode.json under the "lsp" key.
    # OpenCode resolves these via the declared command — the server binary must be on PATH.
    local -A OPENCODE_LSP_CONFIGS=(
        [python]='{"command":["pyright-langserver","--stdio"],"extensions":[".py"]}'
        [node]='{"command":["typescript-language-server","--stdio"],"extensions":[".js",".ts",".jsx",".tsx"]}'
        [rust]='{"command":["rust-analyzer"],"extensions":[".rs"]}'
        [go]='{"command":["gopls"],"extensions":[".go"]}'
    )

    install_claude_plugins() {
        local lang="$1"
        local plugin

        [[ -n "${CLAUDE_PLUGINS[$lang]+_}" ]] || return 0
        command -v claude >/dev/null 2>&1 || return 0

        plugin="${CLAUDE_PLUGINS[$lang]}"
        if dry_run; then
            would "lsp" "install the Claude plugin for $lang: $plugin@claude-plugins-official"
            return 0
        fi
        echo "  ...[lsp] Installing Claude plugin for $lang: $plugin"
        # claude prints its own success line; only surface failures ourselves.
        # Name the marketplace: unqualified names can resolve to the plugin directory instead,
        # installing a second copy beside the one settings.json enables.
        claude plugins install "$plugin@claude-plugins-official" || echo "  ❗ [lsp] claude: failed to install $plugin"
    }

    configure_opencode_lsp() {
        local target="$HOME/.config/opencode/opencode.json"
        local lang config_json patch merged

        command -v opencode >/dev/null 2>&1 || return 0

        if [[ ! -f "$target" ]]; then
            echo "  ...[lsp] opencode: config not found; skipping LSP merge"
            return 0
        fi

        if ! command -v jq >/dev/null 2>&1; then
            echo "  ❗ [lsp] opencode: jq not installed; cannot merge LSP config"
            return 0
        fi

        patch="{}"
        for lang in "$@"; do
            [[ -n "${OPENCODE_LSP_CONFIGS[$lang]+_}" ]] || continue
            config_json="${OPENCODE_LSP_CONFIGS[$lang]}"
            patch=$(printf '%s' "$patch" | jq --arg key "$lang" --argjson val "$config_json" '. + {($key): $val}')
        done

        [[ "$patch" == "{}" ]] && return 0

        echo "  ...[lsp] opencode: merging LSP entries: $(printf '%s' "$patch" | jq -r '[keys[]] | join(", ")')"

        merged=$(jq --argjson lsp "$patch" '.lsp = ((.lsp // {}) + $lsp)' "$target") || {
            echo "  ❗ [lsp] opencode: jq merge failed"
            return 1
        }

        write_atomic "lsp" "$merged" "$target" \
            "  ✅ [lsp] opencode: LSP config merged" \
            "  ❗ [lsp] opencode: failed to write merged config"
    }

    local -a DETECTED_LANGS
    mapfile -t DETECTED_LANGS < <(detect_languages)

    if [[ ${#DETECTED_LANGS[@]} -eq 0 ]]; then
        echo "  ...[lsp] No languages detected; skipping"
    else
        echo "  ...[lsp] Detected: ${DETECTED_LANGS[*]}"

        local lang
        for lang in "${DETECTED_LANGS[@]}"; do
            install_claude_plugins "$lang"
        done

        configure_opencode_lsp "${DETECTED_LANGS[@]}"
    fi
}

section_lsp || echo "  ❗ [lsp] Section encountered an error; continuing with the rest of the install"

# -----------------------------------------------------------------------------
# Finish
# -----------------------------------------------------------------------------

echo ""
if dry_run; then
    echo "🔍 Dry run complete; nothing was changed. Run without --dry-run to apply."
else
    echo "🎉 Dotfiles installation complete"
fi
