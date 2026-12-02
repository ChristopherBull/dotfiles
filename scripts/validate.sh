#!/usr/bin/env bash
#
# Lints the repo's scripts and configs. CI runs it on every tracked file; the
# pre-commit hook runs it on the staged ones.
#
# Usage: scripts/validate.sh [file...]
#
# A missing linter is skipped with a note so the hook stays light on machines
# without pwsh or PyYAML. VALIDATE_STRICT=1 (set in CI) makes it an error.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

STRICT="${VALIDATE_STRICT:-0}"
status=0

if [[ $# -eq 0 ]]; then
    # A read loop rather than mapfile: macOS ships Bash 3.2.
    files=()
    while IFS= read -r -d '' file; do
        files+=("$file")
    done < <(git ls-files -z)
else
    files=("$@")
fi

sh_files=() json_files=() yaml_files=() ps_files=()
for file in "${files[@]}"; do
    # The hook passes staged paths, which can include deletions and renames.
    [[ -f "$file" ]] || continue
    case "$file" in
        *.sh|.githooks/*) sh_files+=("$file") ;;
        *.json) json_files+=("$file") ;;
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
        shellcheck "${sh_files[@]}" || status=1
    else
        missing shellcheck "${#sh_files[@]} shell"
    fi
fi

if [[ ${#json_files[@]} -gt 0 ]]; then
    if command -v jq >/dev/null 2>&1; then
        echo "JSON (jq): ${#json_files[@]} file(s)"
        for file in "${json_files[@]}"; do
            jq empty "$file" || { echo "❗ $file" >&2; status=1; }
        done
    else
        missing jq "${#json_files[@]} JSON"
    fi
fi

if [[ ${#yaml_files[@]} -gt 0 ]]; then
    # Probe with -I too: the check itself runs isolated from user site-packages.
    if python3 -I -c 'import yaml' >/dev/null 2>&1; then
        echo "YAML (PyYAML): ${#yaml_files[@]} file(s)"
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
    else
        missing "python3 with PyYAML" "${#yaml_files[@]} YAML"
    fi
fi

if [[ ${#ps_files[@]} -gt 0 ]]; then
    if ! command -v pwsh >/dev/null 2>&1; then
        missing pwsh "${#ps_files[@]} PowerShell"
    elif ! pwsh -NoProfile -NonInteractive -Command \
        'if (-not (Get-Module -ListAvailable -Name PSScriptAnalyzer)) { exit 1 }' >/dev/null 2>&1; then
        missing "PSScriptAnalyzer (Install-Module PSScriptAnalyzer -Scope CurrentUser)" "${#ps_files[@]} PowerShell"
    else
        echo "PowerShell (PSScriptAnalyzer): ${#ps_files[@]} file(s)"
        pwsh -NoProfile -NonInteractive -File scripts/Invoke-Lint.ps1 "${ps_files[@]}" || status=1
    fi
fi

exit "$status"
