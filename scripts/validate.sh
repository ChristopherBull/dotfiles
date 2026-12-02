#!/usr/bin/env bash
#
# Lints the repo's scripts and configs. CI runs it on every tracked file; the
# pre-commit hook runs it on the staged ones.
#
# Usage: scripts/validate.sh [file...]
#
# A missing linter is skipped with a note so the hook stays light on machines
# without pwsh or PyYAML. VALIDATE_STRICT=1 (set in CI) makes it an error.
# VALIDATE_SKIP_POWERSHELL=1 skips PowerShell (CI, when none changed), and
# VALIDATE_PS_COMPAT=1 adds the slow 5.1 command checks (scripts/Invoke-Lint.ps1).
# Each linter reports how long it took. actionlint is optional, even in strict
# mode: the Dev Container has it, CI's image doesn't.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

STRICT="${VALIDATE_STRICT:-0}"
status=0

# Seconds since the epoch, to a microsecond where Bash 5 has EPOCHREALTIME
# (macOS's Bash 3.2 falls back to whole seconds). Some locales use a comma.
now() {
    local t="${EPOCHREALTIME:-$(date +%s)}"
    echo "${t/,/.}"
}

# Prints how long it has been since $1, a time from now().
took() {
    awk -v start="$1" -v end="$(now)" 'BEGIN { printf "  ⏱  %.1fs\n", end - start }'
}

run_start="$(now)"

if [[ $# -eq 0 ]]; then
    # A read loop rather than mapfile: macOS ships Bash 3.2.
    files=()
    while IFS= read -r -d '' file; do
        files+=("$file")
    done < <(git ls-files -z)
else
    files=("$@")
fi

sh_files=() json_files=() yaml_files=() ps_files=() workflow_files=()
for file in "${files[@]}"; do
    # The hook passes staged paths, which can include deletions and renames.
    [[ -f "$file" ]] || continue
    case "$file" in
        *.sh|.githooks/*) sh_files+=("$file") ;;
        *.json) json_files+=("$file") ;;
        .github/workflows/*.yml|.github/workflows/*.yaml) yaml_files+=("$file"); workflow_files+=("$file") ;;
        *.yml|*.yaml) yaml_files+=("$file") ;;
        *.ps1|*.psm1|*.psd1) ps_files+=("$file") ;;
    esac
done

# Prints the skip note, or fails the run when strict.
missing() {
    if [[ "$STRICT" == 1 ]]; then
        echo "❗ $1 not available" >&2
        status=1
    else
        echo "⏩ Skipping $2 file(s): $1 not available"
    fi
}

if [[ ${#sh_files[@]} -gt 0 ]]; then
    if command -v shellcheck >/dev/null 2>&1; then
        echo "Shell (shellcheck): ${#sh_files[@]} file(s)"
        start="$(now)"
        shellcheck "${sh_files[@]}" || status=1
        took "$start"
    else
        missing shellcheck "${#sh_files[@]} shell"
    fi
fi

if [[ ${#json_files[@]} -gt 0 ]]; then
    if command -v jq >/dev/null 2>&1; then
        echo "JSON (jq): ${#json_files[@]} file(s)"
        start="$(now)"
        for file in "${json_files[@]}"; do
            jq empty "$file" || { echo "❗ $file" >&2; status=1; }
        done
        took "$start"
    else
        missing jq "${#json_files[@]} JSON"
    fi
fi

if [[ ${#yaml_files[@]} -gt 0 ]]; then
    # Probe with -I too: the check itself runs isolated from user site-packages.
    if python3 -I -c 'import yaml' >/dev/null 2>&1; then
        echo "YAML (PyYAML): ${#yaml_files[@]} file(s)"
        start="$(now)"
        python3 -I -c '
import sys, yaml
failed = False
for path in sys.argv[1:]:
    try:
        with open(path) as handle:
            list(yaml.safe_load_all(handle))
    except yaml.YAMLError as error:
        print(f"❗ {path}: {error}", file=sys.stderr)
        failed = True
sys.exit(failed)
' "${yaml_files[@]}" || status=1
        took "$start"
    else
        missing "python3 with PyYAML" "${#yaml_files[@]} YAML"
    fi
fi

if [[ ${#workflow_files[@]} -gt 0 ]]; then
    if command -v actionlint >/dev/null 2>&1; then
        echo "GitHub workflows (actionlint): ${#workflow_files[@]} file(s)"
        start="$(now)"
        actionlint "${workflow_files[@]}" || status=1
        took "$start"
    else
        echo "⏩ Skipping ${#workflow_files[@]} workflow file(s): actionlint not installed (optional)"
    fi
fi

if [[ ${#ps_files[@]} -gt 0 ]]; then
    if [[ "${VALIDATE_SKIP_POWERSHELL:-0}" == 1 ]]; then
        echo "⏩ Skipping ${#ps_files[@]} PowerShell file(s): VALIDATE_SKIP_POWERSHELL=1"
    elif ! command -v pwsh >/dev/null 2>&1; then
        missing pwsh "${#ps_files[@]} PowerShell"
    else
        compat=""
        [[ "${VALIDATE_PS_COMPAT:-0}" == 1 ]] && compat=", with 5.1 command checks"
        echo "PowerShell (PSScriptAnalyzer${compat}): ${#ps_files[@]} file(s)"
        start="$(now)"
        # Invoke-Lint.ps1 exits 3 when PSScriptAnalyzer isn't installed, which
        # saves starting pwsh a second time just to check.
        code=0
        pwsh -NoProfile -NonInteractive -File scripts/Invoke-Lint.ps1 "${ps_files[@]}" || code=$?
        case "$code" in
            0) took "$start" ;;
            3) missing "PSScriptAnalyzer (Install-Module PSScriptAnalyzer -Scope CurrentUser)" "${#ps_files[@]} PowerShell" ;;
            *) status=1; took "$start" ;;
        esac
    fi
fi

echo "Total:"
took "$run_start"
exit "$status"
