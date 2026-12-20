# dotfiles

[![Validate](https://github.com/ChristopherBull/dotfiles/actions/workflows/validate.yml/badge.svg)](https://github.com/ChristopherBull/dotfiles/actions/workflows/validate.yml)

Personal workspace and terminal configuration files. Sync my development environment preferences across different machines and Dev Containers. Maintains a consistent settings when working with disposable environments like Dev Containers.

Configure the environment, not provision it.

## Features

- Terminal customisations
- Editor configurations
- Development environment settings
- Cross-platform compatibility

## Installation

### For Docker Sandboxes (Recommended)

Docker Sandboxes (`sbx`) are the preferred way to isolate agents. Install these
dotfiles on the `sbx` host as below; `sbx env run` then applies them to every
new sandbox. See [Docker Sandboxes](#docker-sandboxes-agent-sandbox).

### For Dev Containers


Dev Container support is built-in for automatic environment setup. To apply to all workspaces and Dev Containers, add the following to the User `settings.json`:

```json
{
    "dotfiles.repository": "https://github.com/YOURNAME/dotfiles",
    "dotfiles.targetPath": "~/dotfiles",
    "dotfiles.installCommand": "install.sh"
}
```

### Manual Installation

1. Clone the repository:

    ```bash
    git clone https://github.com/YOURNAME/dotfiles.git ~/.dotfiles
    ```

2. Run the installation script:

    ```bash
    cd ~/.dotfiles && ./install.sh
    ```

    > [!NOTE]
    > Each section (zsh, `gh`, Starship, VS Code, etc.) fails independently — an
    > error in one won't stop the rest from installing.

    It runs non-interactively by default. Steps that need root (installing
    packages, changing the login shell) only run as root or through
    passwordless sudo, as in Dev Containers; otherwise they are skipped with a
    hint. Pass `--sudo` (or set `DOTFILES_SUDO=1`) to let sudo prompt for a
    password:

    ```bash
    ./install.sh --sudo
    ```

    It installs any missing zsh, `gh`, ShellCheck, `jq`, Starship, eza, a Nerd
    Font and Claude Code. Starship and Claude Code go into `~/.local/bin`, so
    they never need root.

    To preview first, pass `--dry-run` (or set `DOTFILES_DRY_RUN=1`). Every
    change is listed as `🔍 Would …` and JSON merges are shown as a diff;
    nothing is written. `install.ps1 -WhatIf` does the same on Windows.

    ```bash
    ./install.sh --dry-run
    ```

    The checks still look at the machine as it is, so a tool an earlier step
    would install can show as missing further down.

## VS Code User Settings

[`.config/.vscode/user.settings.json`](/.config/.vscode/user.settings.json) is
**merged** into your VS Code user `settings.json` by both installers (dotfiles
values win; your other settings are kept). VS Code allows comments and trailing
commas in that file, which jq can't read, so the installers strip them before
merging. When that changes the file, the original is saved alongside it as
`settings.json.bak.<timestamp>` first.

**Summary of included settings:**

- Dotfiles integration: repository URL, target path, and install command for Dev Containers
- Terminal and shell preferences for Linux (ensure to not override shell customisations)
- Default Dev Container features (e.g., Zsh, Starship prompt, Open Code)
- Default IDE extensions

> [!TIP]
> The typical base devcontainer image [`mcr.microsoft.com/devcontainers/base`](https://mcr.microsoft.com/en-us/artifact/mar/devcontainers/base/about) pre-installs common dependencies for development, including `zsh`. You can enable it in User `settings.json`:
>
> ```json
> "dev.containers.defaultFeatures": {
>    "ghcr.io/devcontainers/features/common-utils:2": {
>      "installZsh": true,
>      "configureZshAsDefaultShell": true
>    },
>  },
> ```

## Starship theme

[`.config/starship/starship.toml`](/.config/starship/starship.toml) is a
Powerlevel10k Classic-style theme made with
[starlevel10k](https://github.com/odt1/starlevel10k)'s
[configurator](https://odt1.github.io/starlevel10k/configure.html). The answers
are in its header, along with a link that opens the configurator with them
selected. Two changes from the generated file: the previous command's duration
shows from 1 second as `▲ 1m15s`, with a desktop notification after 45 seconds,
and the time is `HH:MM`. `install.sh` symlinks it to `~/.config/starship.toml`.

Other themes live in [`.config/starship/themes/`](/.config/starship/themes).
To try one in the current shell only:

```sh
export STARSHIP_CONFIG=~/dotfiles/.config/starship/themes/catppuccin-powerline.toml
```

## Transient prompt

Once a command is entered, its full Starship prompt collapses to just the `❯`
character, so scrollback stays compact. The snippets live in
[`.config/starship/`](/.config/starship):

- **fish** (`transient.fish`) uses Starship's built-in `enable_transience`.
- **zsh** (`transient.zsh`) is a `zle-line-init` widget, as Starship has no
  native zsh support.
- **PowerShell** (`transient.ps1`) uses Starship's `Enable-TransientPrompt`.
- **cmd** (`.config/clink/starship.lua`) uses Clink's `prompt.transient`.

`install.sh` sources the fish and zsh snippets after `starship init`. For
PowerShell and cmd, see [Windows (PowerShell)](#windows-powershell) and
[cmd](#cmd-windows-through-clink).

## File icons in `ls`

`install.sh` installs [eza](https://github.com/eza-community/eza), a fast `ls`
replacement, and sources aliases for bash, zsh
([`.config/eza/aliases.sh`](/.config/eza/aliases.sh)) and fish
([`.config/eza/aliases.fish`](/.config/eza/aliases.fish)):

| Alias | Runs |
| --- | --- |
| `ls` | `eza --icons --group-directories-first` |
| `ll` | `eza -l --icons --git --group-directories-first` |
| `la` | `eza -la --icons --git --group-directories-first` |
| `lt` | `eza --tree --icons --level=2` |

The aliases are only set when `eza` is on `PATH`, so `ls` keeps working where
it isn't installed.

### Nerd Font

The icons (and the Starship prompt) need a [Nerd Font](https://www.nerdfonts.com/).
`install.sh` installs FiraCode Nerd Font, the font the Ghostty config uses: with
pacman on Arch, Homebrew on macOS, and otherwise as a per-user download into
`~/.local/share/fonts`. It skips machines without fontconfig (likely headless).

Inside WSL or a Dev Container the terminal runs on the host, so a font installed
there would never be used. `install.sh` skips it and says so instead: install
the font on the host (on Windows, [`install.ps1`](#windows-powershell) does it
without admin), then select it in your terminal and in VS Code's
`terminal.integrated.fontFamily`.

## Windows (PowerShell)

`install.sh` doesn't run on Windows; [`install.ps1`](/install.ps1) is its
counterpart, and `install.sh` stays the source of truth. It **never needs
admin**, so it works on managed machines, and is safe to re-run. Clone the repo
on Windows (not inside WSL), then from a normal (not elevated) terminal:

```powershell
git clone https://github.com/YOURNAME/dotfiles.git $HOME\dotfiles
cd $HOME\dotfiles
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

`-ExecutionPolicy Bypass` applies to that one process only. Everything installs
for the current user: winget runs with `--scope user`, `gh` comes from its
portable release (its winget MSI can ask for admin), fonts and environment
variables go under `HKCU`, and modules go to `CurrentUser`. It warns if it is
run elevated, since per-user installs would then land in the admin account.

Windows symlinks need admin or Developer Mode, so files that `install.sh`
symlinks are **copied** instead (re-run to refresh them), and skill folders are
linked with directory **junctions**, which need neither.

| `install.sh` section | `install.ps1` |
| --- | --- |
| `~/.local/bin` on `PATH` | Adds `~\.local\bin` to the user `PATH`. The scripts in it are Linux-only. |
| `gh`, ShellCheck, `jq` | Portable `gh` release; ShellCheck and `jq` with winget. |
| Starship | winget, plus a user `STARSHIP_CONFIG` pointing at this repo's theme (PowerShell and cmd both read it). |
| eza | [Terminal-Icons](https://github.com/devblackops/Terminal-Icons), its PowerShell counterpart. |
| Nerd Font | FiraCode Nerd Font, per user. Windows Terminal also draws WSL, so this fixes the icons there too. |
| Shell rc lines | A managed block in the Windows PowerShell 5.1 and PowerShell 7 profiles (below). |
| OpenCode, VS Code | Same copy-or-merge logic, with jq, at the Windows paths. |
| Git attributes, identity | Copied to `~\.config\git\attributes`; warns if `user.name`/`user.email` is unset. |
| Claude Code | Native installer; `CLAUDE.md`, statusline, usage gate and `settings.json` (merged); skills as junctions. |
| Claude Code token | The profile block reads it from Credential Manager; see [Claude Code token](#claude-code-token). |
| Docker Sandboxes (sbx) defaults | Not yet; see [Known gaps](#known-gaps). |
| zsh, Ghostty, fastfetch, Dev Container Claude fix | Not applicable on Windows. |

It also downloads starlevel10k's `p10k-starship.ps1` to `$HOME\p10k-starship`.
Starship's PowerShell setup leaves out `right_format`, so without it the
theme's `─╯` corner is missing. It has no licence, so it isn't copied into
this repo.

The profile block is rewritten on each run, so don't edit inside it. It
replaces a hand-added `Invoke-Expression (&starship init powershell)` line, and
leaves Starship out on a machine without it:

```powershell
# >>> dotfiles (managed by install.ps1; edits inside are overwritten) >>>
if (Test-Path '...\dotfiles\.config\claude\oauth-token.ps1') { . '...\dotfiles\.config\claude\oauth-token.ps1' }
if (Get-Module -ListAvailable -Name Terminal-Icons) { Import-Module -Name Terminal-Icons }
if (Get-Command starship -ErrorAction SilentlyContinue) {
    Invoke-Expression (&starship init powershell)
    if (Test-Path '...\p10k-starship.ps1') { . '...\p10k-starship.ps1' }
    . '...\dotfiles\.config\starship\transient.ps1'
}
# <<< dotfiles <<<
```

### Known gaps

`install.ps1` prints each of these as a ⚠️ `TODO`, with a matching comment in
the script:

- **Claude Code statusline** is untested on native Windows. `settings.json`
  runs it through `bash`, so it needs Git for Windows and `jq` on `PATH`, and
  may need a PowerShell port.
- **OpenCode's config path** on Windows is assumed to be
  `~\.config\opencode\opencode.json`, as on Linux; unconfirmed.
- **Language LSP plugins** aren't set up: `install.sh` derives them from the
  Dev Container's project, and there is no project to inspect at install time.
- **Docker Sandboxes (sbx) defaults** aren't set up: `~\.sbxenv.yaml` and
  the dotfiles kit's folder are untried with sbx on Windows.
- **Group Policy execution policies** of `AllSigned` or `Restricted` stop the
  profile loading this repo's unsigned scripts.
- **Constrained Language Mode** (forced by some Device Guard or AppLocker
  policies) blocks parts of the script.

## cmd (Windows, through Clink)

Starship runs in cmd through [Clink](https://chrisant996.github.io/clink/).
[`.config/clink/starship.lua`](/.config/clink/starship.lua) loads it with the
same transient prompt as the other shells. `install.ps1` registers it when Clink
is installed; to do it by hand (adjust the path to wherever the repo is cloned):

```bat
clink installscripts %USERPROFILE%\dotfiles\.config\clink
clink set prompt.transient always
```

## Global configurations

`install.sh` installs a small set of personal, user-scoped configs to your home
directory. Each is auto-discovered by its tool — no per-project wiring — so they
apply across all workspaces and Dev Containers. Project-level config always takes
precedence where it overlaps.

| Source | Installed to | Tool pickup |
| --- | --- | --- |
| [`.config/git/attributes`](/.config/git/attributes) | `~/.config/git/attributes` | Git's default global attributes path (no `git config` needed). |
| [`.config/fastfetch/config.jsonc`](/.config/fastfetch/config.jsonc) | `~/.config/fastfetch/config.jsonc` | fastfetch's config, with a shorter list of modules. CachyOS's fish greeting runs fastfetch. |
| [`.config/claude/CLAUDE.md`](/.config/claude/CLAUDE.md) | `~/.claude/CLAUDE.md` | Claude Code user-scoped memory; layers under any repo `AGENTS.md`. |
| [`.config/claude/settings.json`](/.config/claude/settings.json) | `~/.claude/settings.json` | Claude Code global settings (allowlist, auto mode, statusline, default plugins). |
| [`.config/claude/statusline-command.sh`](/.config/claude/statusline-command.sh) | `~/.claude/statusline-command.sh` | Claude Code statusline, wired up by `settings.json`. |
| [`.config/claude/usage-gate.sh`](/.config/claude/usage-gate.sh) | `~/.claude/usage-gate.sh` | Exits non-zero when the 5-hour window is past a limit (default 80%), so long tasks don't start a new piece of work without enough left. |
| [`.config/claude/skills/*`](/.config/claude/skills) | `~/.claude/skills/*` | Claude Code personal skills, auto-discovered from the user skills dir. |
| [`.config/sbx/sbxenv.yaml`](/.config/sbx/sbxenv.yaml) | `~/.sbxenv.yaml` | Docker Sandboxes defaults, merged into every project's `sbxenv.yaml` by `sbx env`. Only where `sbx` is installed. |
| [`.config/sbx/kits/dotfiles/`](/.config/sbx/kits/dotfiles) | `~/.config/sbx/kits/dotfiles` | The kit `~/.sbxenv.yaml` adds: installs these dotfiles in each new sandbox. |

### Git attributes

Minimal, essential cross-platform line-ending safety only (Windows, macOS, and
Linux/Dev Containers): normalise to LF, force `*.sh`/`*.bash` to LF (CRLF breaks
shebangs in containers) and `*.bat`/`*.cmd` to CRLF. Symlinked, so edits
propagate. Per-repo `.gitattributes` still wins.

### Claude Code

- **`CLAUDE.md`** holds personal preferences only (e.g. British English, working
  style). It is symlinked and loads for every project, layering *under* a repo's
  tool-agnostic `AGENTS.md` — so no Claude-specific file is ever committed to a
  project repo.
- **`settings.json`** carries a conservative allowlist of named, predictable
  build/lint/test tools, auto mode as the default permission mode, the
  statusline hook, and the plugins enabled by default from the official
  marketplace. It is **merged** into any existing
  `~/.claude/settings.json` (array union) via `jq`, so local entries are
  preserved. An existing `permissions.defaultMode` is kept, so an environment
  that chose its own (such as a Docker Sandbox's `bypassPermissions`) keeps it.
  Merging never removes a plugin, so set one to `false` to disable it
  on machines that already have it.
- **`statusline-command.sh`** renders the model, a context-window usage bar, and
  usage bars for the 5-hour and weekly rate limits with their reset times in UK
  time. It is symlinked, and `settings.json` invokes it via `$HOME` so the path
  holds on any machine. Needs `jq`; without it the statusline stays blank.
  Each refresh also writes the latest rate limits to
  `~/.claude/cache/rate-limits.json`, which `usage-gate.sh [max-percent]` reads.
- **`skills/`** holds personal Claude Code skills, one subfolder each. Every
  subfolder is symlinked individually into `~/.claude/skills/`, so unrelated
  skills already installed there are left untouched.
- **Auto-update in Dev Containers.** Features run as root, so a Claude Code
  feature added through `dev.containers.defaultFeatures` leaves its global npm
  package root-owned, and the auto-updater fails with "no write permission to
  npm prefix". When `claude` resolves to a global npm install in a Dev
  Container or Codespace, `install.sh` gives the package
  (`$(npm root -g)/@anthropic-ai`) to the remote user with `sudo chown`, so
  Claude Code can update itself while the feature's image layer stays cached.
  This needs passwordless sudo, or `--sudo`. Native installs (the official
  installer `install.sh` falls back to) already update themselves, so they're
  left alone.

> [!NOTE]
> A global allowlist applies to **every** repo you open, including unfamiliar
> ones. The entries are limited to read-only commands and named tools, but
> dependency installs and test/build commands still execute repo-defined code.
> Scope anything you don't want auto-approved to a project's
> `.claude/settings.local.json` instead.

> [!TIP]
> A global cSpell config is deliberately **not** included. It would accept words
> locally that a repo's CI still flags (a local-dev vs reproducibility gap), so
> spelling conveniences belong in each repo's own `.cspell` config.

### Claude Code token

Claude Code uses a long-lived token from `CLAUDE_CODE_OAUTH_TOKEN` instead of a
browser login, which is how Dev Containers share the host's login. Docker
Sandboxes don't use it: see [Agent login](#docker-sandboxes-agent-sandbox).

The token is set up on the **host** OS only (your Linux, macOS or Windows
machine), never inside a container. It lives in the host's keyring, so it's
never in a file, and every new host shell reads it into the environment. A Dev
Container gets it only when its `devcontainer.json` explicitly passes it
through from the host, as this repo's does:

```json
"remoteEnv": {
    "CLAUDE_CODE_OAUTH_TOKEN": "${localEnv:CLAUDE_CODE_OAUTH_TOKEN}"
}
```

`remoteEnv` is added when VS Code attaches, unlike `containerEnv`, which is
saved in the container's configuration. Containers whose `devcontainer.json`
doesn't pass the token through don't get it, even with these dotfiles installed
in them; Claude Code there asks for `/login`.

On the host, run `claude setup-token`, then store what it prints. Each command
prompts for the token, so it stays out of shell history:

| Host | Keyring | Store the token |
| --- | --- | --- |
| Linux (fish, zsh, bash) | Secret Service (GNOME Keyring, KWallet) | `secret-tool store --label='Claude Code OAuth token' service claude-code-oauth-token` |
| macOS (zsh, fish, bash) | Keychain | `security add-generic-password -U -a "$USER" -s claude-code-oauth-token -w` |
| Windows (PowerShell) | Credential Manager | `cmdkey /generic:claude-code-oauth-token /user:claude /pass` |

`install.sh` sources [`.config/claude/oauth-token.sh`](/.config/claude/oauth-token.sh)
(bash, zsh) or [`oauth-token.fish`](/.config/claude/oauth-token.fish) from each
installed shell's rc file, installs `secret-tool` on Linux if it's missing
(`libsecret`, or `libsecret-tools` on Debian and Ubuntu), and says whether the
keyring holds a token yet. `install.ps1` dot-sources
[`oauth-token.ps1`](/.config/claude/oauth-token.ps1) from the PowerShell
profile block. The snippets do nothing when the variable is already set, inside
containers (there's no keyring, and the token can only come from the host), or
when no token is stored.

Open a new host terminal, then check it without printing the token:
`echo "${CLAUDE_CODE_OAUTH_TOKEN:0:12}"` in bash or zsh,
`string sub -l 12 -- $CLAUDE_CODE_OAUTH_TOKEN` in fish, or
`$env:CLAUDE_CODE_OAUTH_TOKEN.Substring(0, 12)` in PowerShell. It should start
`sk-ant-oat`.

- **VS Code** must see the variable for `devcontainer.json`'s `${localEnv:…}`
  to pass it in. On Linux and macOS, VS Code started from the desktop reads the
  login shell's environment, so it does; quit VS Code fully after storing the
  token. On Windows it doesn't, so start it with `code` from PowerShell.
- **cmd** gets the token only when started from PowerShell.
- **Linux over SSH** has no desktop session bus, so `secret-tool` can't reach
  the keyring and the token isn't set.
- To replace the token, run the store command again (`-U` updates the macOS
  item). Never `export` it on the command line: that saves it in history.

## Docker Sandboxes (agent sandbox)

The preferred way to isolate agents. On a host with [`sbx`](https://docs.docker.com/ai/sandboxes/), `install.sh`
links `~/.sbxenv.yaml`. A plain `sbx env run` in any project with an
`sbxenv.yaml` then merges the two, so every sandbox gets:

- **These dotfiles**, from [the kit](/.config/sbx/kits/dotfiles): it clones
  this repo in the sandbox when it's created, runs `install.sh` (output in
  `~/.local/state/sbx-dotfiles.log`), makes zsh the login shell, and lets the
  hosts the install needs through the network only while it runs.
- **Claude Code transcripts that outlive the sandbox**: each project's
  `~/.claude/projects` (sessions and memory) is linked to a host folder,
  `~/.local/share/sbx-claude/<project path>`, so `claude --resume` still finds
  them after `sbx env rm`. A sandbox mounts only its own project's folder, and
  with it those of projects nested inside it.
- **No shared skills store** (`skills: off`), which would otherwise sit
  read-only over the skills `install.sh` links.
- **Your Git identity**, copied from the host's `user.name` and `user.email`
  after each create, so it never has to be kept in this repo.
- **A `<name>.sbx` SSH host**, for VS Code Remote-SSH and tmux, from
  `sbx setup ssh` after each create.

**Agent login** doesn't use `CLAUDE_CODE_OAUTH_TOKEN` or `setup-token`. Run
`/login` in Claude Code inside any sandbox (or `sbx secret set -g anthropic`
for an API key): `sbx` keeps the credential on the host and its proxy adds it
to requests, so sandboxes hold only placeholder tokens. One `/login` is stored
globally (`sbx secret ls` shows `(global) service anthropic (oauth
configured)`), so it covers every sandbox created after it.
Never pass the token in an `sbxenv.yaml`: it would put the real token inside.

The kit clones `https://github.com/ChristopherBull/dotfiles`, so a sandbox
gets what's pushed, not local edits. Naming env files on the command line
skips `~/.sbxenv.yaml`; list it first to keep it. The project's file wins
where they differ.

## Dev Container (agent sandbox)

[`.devcontainer/`](/.devcontainer) is a lightweight sandbox for running AI
agents on this repo: the `mcr.microsoft.com/devcontainers/base:ubuntu` image,
the tools CI uses (shellcheck, `jq`, PyYAML, PowerShell with PSScriptAnalyzer)
plus actionlint for the workflows, gitleaks for the hooks, fish (the desktop's
shell, so its config can be tried here), and Claude Code from its native
installer (no Node).

- **Login:** store a `claude setup-token` token in the **host's** keyring
  (see [Claude Code token](#claude-code-token)). Host shells export it as
  `CLAUDE_CODE_OAUTH_TOKEN`, and `devcontainer.json` explicitly passes it
  through (`remoteEnv`), so no credentials are stored in the container. If the
  host hasn't got it, run `/login` inside, which saves a login to that
  container's volume.
- **Claude Code's config** lives in a per-project volume
  (`claude-code-config-<id>`), so it survives rebuilds but isn't shared with
  other projects: one project's settings, hooks, plugins and transcripts
  can't reach another's.
- **Permissions:** when VS Code installs these dotfiles in the container (the
  `dotfiles.*` user settings), it brings auto mode and the sandboxing
  preference in `CLAUDE.md`.

> [!WARNING]
> The container isolates the filesystem, not the network: there is no
> outbound firewall. VS Code also forwards your Git credentials and SSH agent
> into it by default, so an agent there can push as you.

## Git hooks

The installers set `core.hooksPath=.githooks` in this clone only (other repos
keep their own hooks), which enables:

- **`pre-commit`**: runs [`scripts/validate.sh`](/scripts/validate.sh) on the
  staged files (shellcheck, `jq`, PyYAML, and PSScriptAnalyzer when `pwsh` is
  installed), then scans the staged changes for secrets with
  [gitleaks](https://github.com/gitleaks/gitleaks). gitleaks is free and needs
  no account or config. The installers install it (pacman, Homebrew, apt, dnf
  or winget; root steps follow `--sudo` as usual), except in Dev Containers and
  Codespaces, where the scan is skipped with a note to keep container creation
  fast.
- **`commit-msg`**: rejects subjects that aren't
  [Conventional Commits](https://www.conventionalcommits.org/), e.g.
  `feat(install): add a dry run`.

CI runs the same `scripts/validate.sh` on every file, with
`VALIDATE_STRICT=1` so a missing linter fails instead of being skipped. The
hook lints each staged file's working-tree copy, so unstaged edits to a partly
staged file are checked too. Bypass both hooks once with `git commit --no-verify`.

## Customisation

To customise for your environment:

1. Fork this repository
2. Modify configuration files as needed
3. Update the repository URL in your `settings.json`
