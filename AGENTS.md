# AGENTS.md

Personal dotfiles for an Arch/CachyOS desktop (fish, Ghostty), Dev Containers
and Codespaces (zsh), macOS (Homebrew) and Windows (PowerShell, cmd through
Clink). [`README.md`](README.md) documents what is installed and where it is
linked; this file covers how to change it.

## Installers

- **`install.sh` is the source of truth.** `install.ps1` is its Windows
  counterpart. A new `install.sh` section needs a port, or an entry in
  `install.ps1`'s "Not ported" section; if it should apply on Windows but
  doesn't yet, add a `Write-Todo` and a line under "Known gaps" in the README.
- **One function per section, failing on its own:**
  `section_x() { ... }` followed by
  `section_x || echo "  ❗ [label] Section encountered an error; continuing with the rest of the install"`.
  One section failing must never stop the rest.
- **Safe to re-run.** Detect first, then act: report "already installed",
  "already linked" or "no change needed" rather than redoing work.
- **Every change has a dry run.** `install.sh --dry-run` and
  `install.ps1 -WhatIf` must change nothing. In `install.sh`, put each write
  behind `dry_run` and report it with `would "label" "<what>"`, or use a
  helper that already does (`symlink`, `link_config`, `write_atomic`,
  `configure_for_installed_shells`, `install_package`); don't print a ✅ line
  for a change a dry run skipped. In `install.ps1`, gate it with
  `Test-ShouldChange`. `scripts/test-dry-run.sh` (run in CI) fails if a dry
  run touches the home folder, the repo or the installed packages.
- **Non-interactive by default.** Root steps go through `as_root`, gated by
  `can_root`; sudo may prompt only with `--sudo` (`DOTFILES_SUDO=1`). Never
  call `sudo` directly; skip with `$ROOT_HINT` instead.
- **Use the helpers** rather than raw `ln`/`cp`/`>`: `symlink` (the `ln -sf`
  replacement), `link_config` (backs up a real file before linking),
  `write_atomic`, `add_line_if_missing`,
  `replace_line_if_present`, `configure_for_installed_shells` (every installed
  shell, not a guessed "current" one), `install_package` (brew, apt-get, dnf,
  pacman) and `$JQ_DEEPMERGE`.
- **Link or merge.** Files the dotfiles fully own are symlinked. Files an app
  also writes (Claude Code, VS Code and OpenCode settings) are merged with
  jq: objects recursively with the dotfiles side winning, arrays unioned. A
  merge never removes anything, so turning something off (e.g. a plugin)
  means setting it to `false`, not deleting the key.
- **Status lines** are indented two spaces with a `[label]` and one icon:
  ✅ done or already fine, ❗ a problem, ⏩ skipped, 👉 a hint for the user,
  `...` progress. Each message must say which case actually applied; don't
  print a fix-it message on a path where nothing needed fixing.
- **Dev Containers** run `install.sh` as the remote user on every container
  create, so keep it fast. Devcontainer features install as root, which can
  leave their files root-owned; see `section_claude_update`.

## Windows (`install.ps1`)

- No admin rights: winget with `--scope user`, per-user fonts, `CurrentUser`
  modules. Files `install.sh` symlinks are copied (re-run to refresh) and
  skill folders use directory junctions, since symlinks need admin or
  Developer Mode.
- **ASCII only.** Windows PowerShell 5.1 reads BOM-less scripts as ANSI; build
  icons from code points (`[char]::ConvertFromUtf32`), as the script does.
- Must run on Windows PowerShell 5.1 and PowerShell 7.
  `PSScriptAnalyzerSettings.psd1` checks 5.1 syntax on every run; CI also
  checks commands and types against 5.1 (`VALIDATE_PS_COMPAT=1`), which is
  too slow for the hook.

## Checks

- `scripts/validate.sh [file...]` runs shellcheck, `jq`, PyYAML and
  PSScriptAnalyzer (when `pwsh` is installed). CI runs it on every file with
  `VALIDATE_STRICT=1`; the `pre-commit` hook runs it on staged files, then
  gitleaks. Run it before declaring work done.
- To try an `install.sh` section without touching the rest of `$HOME`, source
  just that function with stubbed helpers, e.g.
  `bash -c 'source <(sed -n "/^section_x() {/,/^}/p" install.sh); can_root(){ return 1; }; section_x'`.
- `.devcontainer/` is the sandbox agents work in. When CI gains a tool, add
  it to `.devcontainer/post-create.sh` too, so the checks run there.
- CI is one job on `ubuntu-latest` (free for this public repo; its image
  ships pwsh, PSScriptAnalyzer, shellcheck and jq), with a 10-minute timeout.
  Pull requests skip PowerShell linting unless PowerShell or its lint setup
  changed, and Markdown-only changes skip CI. `scripts/validate.sh` prints
  each linter's duration: check it before adding a slow step.
- Shell scripts must stay LF (`.config/git/attributes`): CRLF breaks shebangs
  in containers.

## Conventions

- British English in code comments, messages and docs.
- Conventional Commits, enforced by `.githooks/commit-msg`. Scopes in use:
  `install`, `windows`, `claude`, `starship`, `eza`, `font`, `ghostty`, `ci`,
  and skill names such as `resolve-pr`.
- Adding a linked file means a row in the README's "Global configurations"
  table and, where it needs explaining, a section of its own.

## Deliberately left out

- **Language runtimes and version managers** (mise, Node, npx): runtime
  choice is per project.
- **A global cSpell config:** it would accept words locally that a repo's CI
  still flags.
- **Personal identity and secrets:** the Git identity is never stored here:
  `install.sh` only checks it, and `~/.sbxenv.yaml` copies the host's into
  each Docker Sandbox. Tokens belong in environment variables.
  `CLAUDE_CODE_OAUTH_TOKEN` exists only on the host OS:
  `.config/claude/oauth-token.*` export it from the host's keyring at shell
  startup and do nothing in containers. A
  container gets it only through an explicit
  `"remoteEnv": { "CLAUDE_CODE_OAUTH_TOKEN": "${localEnv:CLAUDE_CODE_OAUTH_TOKEN}" }`
  in its `devcontainer.json`, as `.devcontainer/` has. Never write a token to
  a file, an rc line, `containerEnv` or the user environment.

## Claude Code files

- `.config/claude/CLAUDE.md` is linked to `~/.claude/CLAUDE.md` and loads in
  **every** project on the machine: keep it to personal preferences, never
  repo-specific instructions.
- `.config/claude/settings.json` is merged into user settings, so its
  permission allowlist applies to every repo. Keep entries to read-only
  commands and named tools.
- Each folder in `.config/claude/skills/` is linked individually into
  `~/.claude/skills/`.
