# shellcheck shell=sh
# sbx's SSH server starts /bin/sh -l, whatever the account's login shell is.
# Hand over to the login shell (zsh, once install.sh has set it), and tell
# VS Code's terminals about it through SHELL. Only from sh, so bash -l stays
# bash.
_login_shell="$(getent passwd "$(id -un)" | cut -d: -f7)"
if [ -x "$_login_shell" ] && [ "$_login_shell" != /bin/sh ] && [ -z "${BASH_VERSION:-}${ZSH_VERSION:-}" ]; then
  export SHELL="$_login_shell"
  case $- in *i*) exec "$_login_shell" -l ;; esac
fi
unset _login_shell
