# Exports Claude Code's long-lived token (from `claude setup-token`) from the OS
# keyring, so it never sits in a file. VS Code started from the desktop reads
# the login shell's environment, so Dev Containers get it too.
# Skipped when it's already set, and in containers (Dev Containers, Codespaces,
# Docker, Podman), which get it only from the host.
if test -z "$CLAUDE_CODE_OAUTH_TOKEN"; and test "$REMOTE_CONTAINERS" != true; and test "$CODESPACES" != true
    and test -z "$container"; and not test -f /.dockerenv; and not test -f /run/.containerenv
    set -l token
    if test (uname -s) = Darwin
        set token (security find-generic-password -s claude-code-oauth-token -w 2>/dev/null)
    else if set -q DBUS_SESSION_BUS_ADDRESS; and type -q secret-tool
        # Without a session bus (e.g. over SSH) secret-tool can't reach the keyring.
        set token (secret-tool lookup service claude-code-oauth-token 2>/dev/null)
    end
    if test -n "$token"
        set -gx CLAUDE_CODE_OAUTH_TOKEN $token
    end
end
