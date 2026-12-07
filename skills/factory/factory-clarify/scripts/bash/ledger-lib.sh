#!/usr/bin/env bash
# ledger-lib.sh — the one record vocabulary every factory-clarify script uses (adlc-workspace#33).
# PowerShell twin: scripts/powershell/ledger-lib.ps1. Sourced, never run.
#
# Record files: a class dir holds records named <PREFIX>-<slug>.md, the
# convention each owning leaf skill writes (ADR-, PDR-, CDR-, ChDR-, EVAL-).
# Anything else in the dir (adr.md / cdr.md / chdr.md / pdr.md / evals.md
# indexes, notes) is not a record. The workflow gate globs use the same
# prefixes, so the inventory, the commit step and the gate see one set.
#
# Status (first word of frontmatter `status:`, lowercased, comment dropped):
#   pending  — proposed, draft, discovered (still needs a ruling; the set
#              change-clarify counts — a record with no status is not pending)
#   accepted — accepted, completed (legacy), published (ChDR after publish)
#   anything else (rejected, superseded, deprecated, …) is neither.

ledger_classes="adr pdr cdr chdr evals"

record_prefix() { # class → file prefix
  case "$1" in
    adr) echo "ADR-" ;;
    pdr) echo "PDR-" ;;
    cdr) echo "CDR-" ;;
    chdr) echo "ChDR-" ;;
    evals) echo "EVAL-" ;;
    *) return 1 ;;
  esac
}

record_glob() { # class → repo-relative drafts glob (the gate's context.records)
  echo ".adlc/drafts/$1/$(record_prefix "$1")*.md"
}

is_record_file() { # class basename → 0 when it is a record of that class
  local p
  p="$(record_prefix "$1")" || return 1
  case "$2" in "$p"*.md) return 0 ;; *) return 1 ;; esac
}

frontmatter_field() { # file field → value of the first `field:` in the leading --- block (no line cap)
  awk -v k="$2" '
    NR == 1 { sub(/\r$/, "") }
    NR == 1 && $0 != "---" { exit }
    { sub(/\r$/, "") }
    NR > 1 && $0 == "---" { exit }
    NR > 1 && index($0, k ":") == 1 { v = substr($0, length(k) + 2); sub(/#.*/, "", v); gsub(/^[ \t"]+|[ \t"]+$/, "", v); print v; exit }
  ' "$1"
}

record_status() { # file → normalized status word ("" when absent)
  frontmatter_field "$1" status | awk '{ print tolower($1) }' | tr -cd 'a-z-'
}

is_pending_status() {
  case "$1" in proposed|draft|discovered) return 0 ;; *) return 1 ;; esac
}

is_accepted_status() {
  case "$1" in accepted|completed|published) return 0 ;; *) return 1 ;; esac
}
