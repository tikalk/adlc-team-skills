#!/usr/bin/env bash
# memory-guard.sh — Layer 5 pre-tool-use deterministic policy evaluator.
# Pure Bash; zero Python; zero skills -> adlc-cli coupling.
#
# Evaluates a mutating tool call against the compiled policy bundle
# (docs/memory/policies/memory-guard.yml, Contract 3) BEFORE execution.
#
# Matcher core (sourcable):
#   mg_globmatch <value> <glob>     -> 0/1; braces {a,b} expand; ** crosses /
#   mg_match <call.json> <bundle>   -> one-line JSON verdict on stdout:
#     {"decision":"deny|allow|warn","reason":"...","record":"..."}
#   Precedence across matching clauses: allow > warn > deny.
#
# CLI (Task 3):
#   memory-guard.sh --check [--bundle <yml>] [--audit <jsonl>]
#     stdin: {"tool":"write|edit|bash","path":"...","command":"...","attended":bool}
#     stdout: exactly one verdict line. Exit: 0 allow, 1 deny, 2 infra error.
#   Failure modes: corrupt/missing bundle or crash => deny when ADLC_RUN_ID is
#   set (unattended, fail-closed); warn with loud stderr + audit line when
#   attended (fail-open).
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-core.sh
source "$_SCRIPT_DIR/memory-core.sh"

# ---------------------------------------------------------------------------
# Brace-glob matcher (pure bash, no external calls in the hot path)
# ---------------------------------------------------------------------------

# Expand top-level {a,b,c} alternatives in a glob: emits one glob per line.
_mg_expand_braces() {
  local glob="$1"
  local depth=0 open=-1 i n ch
  n="${#glob}"
  for ((i = 0; i < n; i++)); do
    ch="${glob:i:1}"
    case "$ch" in
      \{) if [ $depth -eq 0 ]; then open=$i; fi; depth=$((depth + 1)) ;;
      \}) if [ $depth -gt 0 ]; then
            depth=$((depth - 1))
            if [ $depth -eq 0 ]; then
              local pre="${glob:0:open}"
              local body="${glob:open+1:i-open-1}"
              local post="${glob:i+1}"
              local alt sep=,
              while [ -n "$body" ]; do
                alt="${body%%$sep*}"
                if [ "$alt" = "$body" ]; then body=""; else body="${body#*$sep}"; fi
                _mg_expand_braces "$pre$alt$post"
              done
              return 0
            fi
          fi ;;
    esac
  done
  printf '%s\n' "$glob"
}

# Convert a glob pattern to an ERE. ** crosses '/', * and ? do not.
_mg_glob_to_ere() {
  local glob="$1" out="" i n ch nx
  n="${#glob}"
  i=0
  while [ "$i" -lt "$n" ]; do
    ch="${glob:i:1}"
    if [ "$ch" = "*" ]; then
      nx="${glob:i+1:1}"
      if [ "$nx" = "*" ]; then
        i=$((i + 2))
        if [ "${glob:i:1}" = "/" ]; then i=$((i + 1)); fi
        out+=".*"
      else
        i=$((i + 1))
        out+="[^/]*"
      fi
      continue
    fi
    case "$ch" in
      "?") out+="[^/]" ;;
      [\\.^$()|\[\]+]) out+="\\$ch" ;;
      *) out+="$ch" ;;
    esac
    i=$((i + 1))
  done
  printf '%s' "$out"
}

# mg_globmatch <value> <glob> — exit 0 when the value matches ANY brace
# expansion of the glob; exit 1 otherwise.
mg_globmatch() {
  local value="$1" glob="$2" expansion ere
  while IFS= read -r expansion; do
    [ -n "$expansion" ] || continue
    ere="$(_mg_glob_to_ere "$expansion")"
    if [[ "$value" =~ ^${ere}$ ]]; then
      return 0
    fi
  done < <(_mg_expand_braces "$glob")
  return 1
}

# ---------------------------------------------------------------------------
# Bundle parsing + call evaluation (sourcable, no stdout side effects)
# ---------------------------------------------------------------------------

# Parse the compiled bundle into TSV: id \t action \t reason \t record \t match
# (\037-separated key=value pairs). Empty clauses section -> empty TSV.
_mg_parse_bundle() {
  local bundle="$1"
  awk -F'\t' '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    BEGIN { in_c = 0 }
    /^#[ \t]*skipped/ { next }
    /^[ \t]*clauses:[ \t]*\[\][ \t]*$/ { next }
    /^[ \t]*clauses:[ \t]*$/ { in_c = 1; next }
    in_c && /^[^ \t]/ { if (cur_id != "") printf "\001%s\t\001%s\t\001%s\t\001%s\t\001%s\n", cur_id, cur_action, cur_reason, cur_rec, cur_match; cur_id = ""; in_c = 0 }
    !in_c { next }
    {
      line = $0
      ind = 0
      while (substr(line, ind+1, 1) == " ") ind++
      rest = trim(line)
      if (rest ~ /^- [ \t]*id:/) {
        # Flush the previous clause row, then start the new one.
        # Every field carries a \x01 prefix so bash `read` cannot collapse
        # consecutive tabs around empty fields (tab is IFS whitespace).
        if (cur_id != "") printf "\001%s\t\001%s\t\001%s\t\001%s\t\001%s\n", cur_id, cur_action, cur_reason, cur_rec, cur_match
        id = trim(substr(rest, 3)); sub(/^id:[ \t]*/, "", id); gsub(/"/, "", id)
        cur_id = id; cur_match = ""; cur_action = ""; cur_reason = ""; cur_rec = ""
        in_m = 0
        next
      }
      if (rest ~ /^match:[ \t]*$/) { in_m = 1; next }
      if (rest ~ /^action:/) { v = rest; sub(/^action:[ \t]*/, "", v); gsub(/"/, "", v); cur_action = v; next }
      if (rest ~ /^reason:/) { v = rest; sub(/^reason:[ \t]*/, "", v); gsub(/^"|"$/, "", v); cur_reason = v; next }
      if (rest ~ /^record:/) { v = rest; sub(/^record:[ \t]*/, "", v); gsub(/"/, "", v); cur_rec = v; next }
      if (in_m) {
        cpos = index(rest, ":")
        if (cpos > 0) {
          k = trim(substr(rest, 1, cpos - 1))
          v = trim(substr(rest, cpos + 1)); gsub(/^"|"$/, "", v)
          if (k == "path_glob" || k == "command_glob" || k == "tool" || k == "attended") {
            cur_match = cur_match (cur_match == "" ? "" : "\037") k "=" v
            next
          }
        }
        next
      }
    }
    END {
      if (cur_id != "") printf "\001%s\t\001%s\t\001%s\t\001%s\t\001%s\n", cur_id, cur_action, cur_reason, cur_rec, cur_match
    }
  ' "$bundle"
}

# Extract a string field from a flat JSON object (one-level, double quotes).
# Pure awk: no jq dependency in the matcher path (jq used only at CLI layer).
_mg_json_field() {
  local json="$1" key="$2"
  awk -v J="$json" -v K="$key" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    BEGIN {
      n = length(J); i = 1
      pat = "\"" K "\""
      p = index(J, pat)
      if (p == 0) { print ""; exit }
      i = p + length(pat)
      while (i <= n && substr(J, i, 1) ~ /[ \t]/) i++
      if (substr(J, i, 1) != ":") { print ""; exit }
      i++
      while (i <= n && substr(J, i, 1) ~ /[ \t]/) i++
      ch = substr(J, i, 1)
      if (ch == "\"") {
        i++
        out = ""
        while (i <= n) {
          c = substr(J, i, 1)
          if (c == "\\") { out = out substr(J, i, 2); i += 2; continue }
          if (c == "\"") break
          out = out c; i++
        }
        print out
        exit
      }
      # bare token (true/false/number)
      out = ""
      while (i <= n && substr(J, i, 1) !~ /[ \t,}]/) { out = out substr(J, i, 1); i++ }
      print out
      exit
    }
  '
}

# Emit one-line JSON verdict via jq -n (Contract: jq -n only for JSON).
_mg_verdict() {
  local decision="$1" reason="$2" record="$3"
  jq -nc --arg d "$decision" --arg r "$reason" --arg rec "$record" \
    '{decision:$d, reason:$r, record:$rec}'
}

# mg_match <call.json> <bundle.yml> — best verdict across matching clauses.
# Precedence: allow > warn > deny. No match => allow with empty reason/record.
mg_match() {
  local call_json="$1" bundle="$2"
  local tool path command attended
  tool="$(_mg_json_field "$call_json" "tool")"
  path="$(_mg_json_field "$call_json" "path")"
  command="$(_mg_json_field "$call_json" "command")"
  attended="$(_mg_json_field "$call_json" "attended")"
  [ -n "$attended" ] || attended="true"

  local best_decision="allow" best_reason="" best_record="" found=0
  local rank_best=0 rank
  # rank: allow=3, warn=2, deny=1 (higher wins)
  local tsv
  tsv="$(_mg_parse_bundle "$bundle")"
  while IFS=$'\t' read -r id action reason record matchf; do
    local ctrl=$'\001'
    id="${id#"$ctrl"}"; action="${action#"$ctrl"}"; reason="${reason#"$ctrl"}"
    record="${record#"$ctrl"}"; matchf="${matchf#"$ctrl"}"
    [ -n "$id" ] || continue
    # Evaluate the clause's match map (\037-separated key=value pairs).
    local ok=1 kv key val glob
    local IFS=$'\037'
    for kv in $matchf; do
      [ -n "$kv" ] || continue
      key="${kv%%=*}"
      val="${kv#*=}"
      case "$key" in
        path_glob)
          glob="$val"
          if ! mg_globmatch "$path" "$glob"; then ok=0; break; fi
          ;;
        command_glob)
          glob="$val"
          if ! mg_globmatch "$command" "$glob"; then ok=0; break; fi
          ;;
        tool)
          # val is an alternation "write|edit|bash" matched against the tool.
          if ! printf '%s' "$tool" | grep -Eq "^(${val})$"; then
            ok=0
            break
          fi
          ;;
        attended)
          if [ "$attended" != "$val" ]; then ok=0; break; fi
          ;;
      esac
    done
    unset IFS
    [ $ok -eq 1 ] || continue
    found=1
    case "$action" in
      allow) rank=3 ;;
      warn)  rank=2 ;;
      deny)  rank=1 ;;
      *)     rank=0 ;;
    esac
    if [ "$rank" -gt "$rank_best" ]; then
      rank_best=$rank
      best_decision="$action"
      best_reason="$reason"
      best_record="$record"
    fi
  done <<< "$tsv"

  if [ "$found" -eq 0 ]; then
    _mg_verdict allow "" ""
  else
    _mg_verdict "$best_decision" "$best_reason" "$best_record"
  fi
}

# ---------------------------------------------------------------------------
# CLI entry (Task 3 wires --check; sourcable for tests until then)
# ---------------------------------------------------------------------------

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "usage: memory-guard.sh --check [--bundle <yml>] [--audit <jsonl>] (stdin: call JSON)" >&2
  exit 2
fi
