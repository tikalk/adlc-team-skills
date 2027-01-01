#!/usr/bin/env bash
# memory-root.sh - print where this working directory's decision records are.
# Read-only: creates nothing. No arguments; run it from the project folder.
# Output: memory_root=<dir>, then one line per record family found, or
# "0 records — no store found".
#
# The three resolver functions are vendored byte-identical from change-clarify's
# chdr-lib.sh; tests/unit/test_resolve_memory_root.py pins the copies.
set -euo pipefail

_memory_root_has_marker() {
    local root="$1" mem fam
    for mem in "docs/adlc/memory" ".adlc/memory"; do
        [[ -d "$root/$mem" ]] || continue
        for fam in adr pdr chdr; do
            if [[ -d "$root/$mem/$fam" || -f "$root/$mem/$fam.md" || -f "$root/$mem/$fam/$fam.md" ]]; then
                return 0
            fi
        done
    done
    return 1
}

_workspace_root_above() {
    local up
    up="$(dirname "$1")"
    while [[ "$up" != "/" ]]; do
        if [[ -f "$up/.gitmodules" || -f "$up/.adlc/workspace.yml" ]]; then
            return 0
        fi
        up="$(dirname "$up")"
    done
    return 1
}

resolve_memory_root() {
    local dir toplevel
    dir="$(pwd -P)"
    toplevel="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || true)"
    while [[ "$dir" != "/" ]]; do
        if _memory_root_has_marker "$dir"; then
            printf '%s\n' "$dir"
            return 0
        fi
        if [[ -f "$dir/.gitmodules" || -f "$dir/.adlc/workspace.yml" ]]; then
            printf '%s\n' "$dir"
            return 0
        fi
        if [[ -n "$toplevel" && "$dir" == "$toplevel" ]] && ! _workspace_root_above "$dir"; then
            printf '%s\n' "$dir"
            return 0
        fi
        dir="$(dirname "$dir")"
    done
    if [[ -n "$toplevel" ]]; then
        printf '%s\n' "$toplevel"
    else
        pwd -P
    fi
}

root="${MEMORY_ROOT:-$(resolve_memory_root)}"
echo "memory_root=$root"
found=0
for fam in adr pdr chdr; do
    # every existing path, canonical layout first, then legacy .adlc/memory
    for path in "$root/docs/adlc/memory/$fam" "$root/docs/adlc/memory/$fam.md" \
                "$root/.adlc/memory/$fam" "$root/.adlc/memory/$fam.md"; do
        [[ -e "$path" ]] || continue
        if [[ -d "$path" ]]; then
            count=$(find "$path/" -type f -iname "$fam-*.md" | wc -l)
            echo "$fam: $path ($((count)) record files)"
        else
            echo "$fam: $path (index file)"
        fi
        found=1
    done
done
if [[ "$found" == 0 ]]; then
    echo "0 records — no store found"
fi
