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
# Status: decision status semantics per record format:
#   - OKF v0.3 records: frontmatter `x-adlc-status` (first word, lowercased;
#     e.g. "Accepted (merged into ...)" -> accepted) is the decision status;
#     lifecycle `status:` (stable/deprecated) is not. A retired lifecycle
#     (deprecated, superseded, archived, obsolete, withdrawn, retired,
#     rejected) still wins over a legacy x-adlc-status saying Accepted.
#   - legacy records: a `### Status: **X**` heading for ChDR (the form
#     change-init writes and the accept flow updates, so it wins — same
#     order as change-clarify's chdr_status), else the first word of
#     frontmatter `status:`; lowercased, comment dropped.
#   pending (ADR/PDR/ChDR/Eval) — proposed, draft, discovered (the set the
#              leaf clarify skills count; a record with no status is not pending)
#   pending (CDR) — open-only, matching team-boot/memory-stats: proposed,
#              draft, raw, captured, clarified, discovered, pending, handed off,
#              or no status. Accepted/rejected/retired statuses are not pending.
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

status_heading() { # file → word from the first `### Status: **word**` heading
  { grep -m1 -oE '^### Status: \*\*[A-Za-z-]+\*\*' "$1" 2>/dev/null || true; } \
    | sed -E 's/^### Status: \*\*//; s/\*\*$//'
}

record_status() { # file [class] → normalized status word ("" when absent)
  local s lifecycle xst
  lifecycle="$(frontmatter_field "$1" status)"
  xst="$(frontmatter_field "$1" x-adlc-status)"
  if [ -n "$xst" ]; then
    # OKF v0.3: x-adlc-status is the decision status; status: is lifecycle.
    # A retired lifecycle still hides a legacy "Accepted (merged into ...)".
    case "$(printf '%s\n' "$lifecycle" | awk '{ print tolower($1) }' | tr -cd 'a-z-')" in
      deprecated|superseded|archived|obsolete|withdrawn|retired|rejected) s="$lifecycle" ;;
      *) s="$xst" ;;
    esac
  elif [ "${2:-}" = chdr ]; then
    # ChDR: the `### Status:` heading wins (change-clarify writes it there).
    s="$(status_heading "$1")"
    [ -n "$s" ] || s="$lifecycle"
  else
    s="$lifecycle"
    [ -n "$s" ] || s="$(status_heading "$1")"
  fi
  printf '%s\n' "$s" | awk '{ print tolower($1) }' | tr -cd 'a-z-'
}

is_pending_status() { # [class] status — CDR uses team-boot/memory-stats open-only rule
  if [ "$#" -eq 2 ]; then
    if [ "$1" = cdr ]; then
      case "$2" in
        ""|proposed|draft|raw|captured|clarified|discovered|pending|handed|handed-off|handedoff) return 0 ;;
        *) return 1 ;;
      esac
    fi
    shift
  fi
  case "$1" in proposed|draft|discovered) return 0 ;; *) return 1 ;; esac
}

is_accepted_status() {
  case "$1" in accepted|completed|published) return 0 ;; *) return 1 ;; esac
}
