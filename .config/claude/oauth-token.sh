# shellcheck shell=bash
# Exports Claude Code's long-lived token (from `claude setup-token`) from the OS
# keyring, so it never sits in a file. VS Code started from the desktop reads
# the login shell's environment, so Dev Containers get it too.
# Skipped when it's already set, and in containers (Dev Containers, Codespaces,
# Docker, Podman), which get it only from the host.
if [ -z "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && [ "${REMOTE_CONTAINERS:-}" != true ] && [ "${CODESPACES:-}" != true ] \
    && [ -z "${container:-}" ] && [ ! -f /.dockerenv ] && [ ! -f /run/.containerenv ]; then
    case "${OSTYPE:-}" in
        darwin*)
            __claude_token="$(security find-generic-password -s claude-code-oauth-token -w 2>/dev/null)"
            ;;
        *)
            # Without a session bus (e.g. over SSH) secret-tool can't reach the keyring.
            if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && command -v secret-tool >/dev/null 2>&1; then
                __claude_token="$(secret-tool lookup service claude-code-oauth-token 2>/dev/null)"
            fi
            ;;
    esac
    if [ -n "${__claude_token:-}" ]; then
        export CLAUDE_CODE_OAUTH_TOKEN="$__claude_token"
    fi
    unset __claude_token
fi
