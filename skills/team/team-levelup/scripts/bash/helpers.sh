#!/usr/bin/env bash
# helpers.sh — Shared utilities for team-levelup skill
set -euo pipefail

ADLC_BRANCH="${ADLC_BRANCH:-adlc}"
TEAM_AI_DIRECTIVES="${TEAM_AI_DIRECTIVES:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

###############################################################################
# 1. PATH & MEMORY ROOT RESOLUTION
###############################################################################

# JSON output always goes through jq -n (no manual string building).

_tl_abs_dir() {
  local d="$1"
  if [[ -d "$d" ]]; then
    (cd -P "$d" 2>/dev/null && pwd -P)
  fi
}

_tl_find_git_toplevel() {
  local start="${1:-$PWD}"
  local top=""
  if command -v git >/dev/null 2>&1; then
    top="$(git -C "$start" rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ -n "$top" && -d "$top" ]]; then
      _tl_abs_dir "$top"
      return 0
    fi
  fi
  local cur
  cur="$(_tl_abs_dir "$start")"
  [[ -n "$cur" ]] || return 1
  while true; do
    if [[ -e "$cur/.git" ]]; then
      printf '%s\n' "$cur"
      return 0
    fi
    local parent
    parent="$(dirname -- "$cur")"
    if [[ "$parent" == "$cur" ]]; then
      return 1
    fi
    cur="$parent"
  done
}

_tl_dir_has_memory_marker() {
  local mem_dir="$1"
  local kind="$2"
  [[ -d "$mem_dir" ]] || return 1
  [[ -f "$mem_dir/index.md" ]] && return 0
  if [[ "$kind" == "canonical" && -f "$mem_dir/subsystems.yml" ]]; then
    return 0
  fi
  local fam
  for fam in adr pdr chdr cdr; do
    if [[ -d "$mem_dir/$fam" || -f "$mem_dir/$fam.md" || -f "$mem_dir/$fam/$fam.md" ]]; then
      return 0
    fi
  done
  return 1
}

_tl_find_memory_dir() {
  local root="$1"
  if _tl_dir_has_memory_marker "$root/docs/adlc/memory" "canonical"; then
    printf '%s\n' "$root/docs/adlc/memory"
    return 0
  fi
  if _tl_dir_has_memory_marker "$root/docs/memory" "legacy"; then
    printf '%s\n' "$root/docs/memory"
    return 0
  fi
  if _tl_dir_has_memory_marker "$root/.adlc/memory" "legacy"; then
    printf '%s\n' "$root/.adlc/memory"
    return 0
  fi
  return 1
}

_tl_is_workspace_root() {
  local d="$1"
  [[ -f "$d/.gitmodules" || -f "$d/.adlc/workspace.yml" ]]
}

_tl_workspace_root_above() {
  local cur="$1"
  local parent
  parent="$(dirname -- "$cur")"
  while [[ "$parent" != "$cur" ]]; do
    if _tl_is_workspace_root "$parent"; then
      return 0
    fi
    cur="$parent"
    parent="$(dirname -- "$cur")"
  done
  return 1
}

resolve_project_memory_root() {
  local start="${1:-$PWD}"
  local cur
  cur="$(_tl_abs_dir "$start")"
  [[ -n "$cur" ]] || cur="$PWD"

  local toplevel=""
  toplevel="$(_tl_find_git_toplevel "$cur" || true)"
  local ws_root=""
  local found=""

  while true; do
    if found="$(_tl_find_memory_dir "$cur")"; then
      printf '%s\n' "$found"
      return 0
    fi

    if _tl_is_workspace_root "$cur"; then
      ws_root="$cur"
      break
    fi

    if [[ -n "$toplevel" && "$cur" == "$toplevel" ]] && ! _tl_workspace_root_above "$cur"; then
      break
    fi

    local parent
    parent="$(dirname -- "$cur")"
    if [[ "$parent" == "$cur" ]]; then
      break
    fi
    cur="$parent"
  done

  if [[ -n "$ws_root" ]]; then
    printf '%s\n' "$ws_root/docs/adlc/memory"
  elif [[ -n "$toplevel" ]]; then
    printf '%s\n' "$toplevel/docs/adlc/memory"
  else
    printf '%s\n' "$start/docs/adlc/memory"
  fi
}

_tl_resolve_base_dirs() {
  if [[ -z "${PROJECT_ROOT:-}" ]]; then
    PROJECT_ROOT="$(_tl_find_git_toplevel "$PWD" || _tl_abs_dir "$PWD" || pwd)"
  elif [[ "$PROJECT_ROOT" != "/" ]]; then
    PROJECT_ROOT="${PROJECT_ROOT%/}"
  fi
  BRANCH="${BRANCH:-$(git branch --show-current 2>/dev/null || echo 'unknown')}"
  [[ -z "$BRANCH" ]] && BRANCH="unknown"

  MEMORY_ROOT="$(resolve_project_memory_root "$PWD")"
  LOCAL_CDR_DRAFTS_DIR="${PROJECT_ROOT}/.adlc/drafts/cdr"
  PROJECT_CDR_DIR="${MEMORY_ROOT}/cdr"
}

resolve_team_levelup_paths() {
  _tl_resolve_base_dirs

  # jq is required here (no silent fallback to the default path when it is missing).
  if ! command -v jq >/dev/null 2>&1; then
    echo "ERROR: jq is required but not installed (https://jqlang.github.io/jq/download/)" >&2
    return 1 2>/dev/null || exit 1
  fi
  TEAM_AI_DIRECTIVES="${TEAM_AI_DIRECTIVES:-}"
  if [[ -z "$TEAM_AI_DIRECTIVES" ]]; then
    # a relative value is relative to the project root
    local f="${PROJECT_ROOT}/.adlc/init-options.json"
    if [[ -f "$f" ]]; then
      TEAM_AI_DIRECTIVES=$(jq -r '.team_ai_directives // empty' "$f" 2>/dev/null || true)
      if [[ -n "$TEAM_AI_DIRECTIVES" && "$TEAM_AI_DIRECTIVES" != "null" ]]; then
        case "$TEAM_AI_DIRECTIVES" in /*|'~'*|[A-Za-z]:*) ;; *) TEAM_AI_DIRECTIVES="${PROJECT_ROOT}/${TEAM_AI_DIRECTIVES#./}" ;; esac
      fi
    fi
  fi
  [[ -z "$TEAM_AI_DIRECTIVES" || "$TEAM_AI_DIRECTIVES" = "null" ]] && TEAM_AI_DIRECTIVES="${PROJECT_ROOT}/team-ai-directives"

  ADLC_BRANCH="adlc"
  ADLC_WORKTREE="/tmp/adlc-worktree-$$"
  CDR_DRAFTS_DIR="drafts/cdr"
  CDR_INDEX_FILE="drafts/cdr/cdr.md"
  REPORTS_DIR="reports"
  SESSIONS_DIR="reports/sessions"
  PROJECTS_DIR="reports/projects"
  CONFIDENCE_FILE="reports/confidence-scores.json"

  echo "PROJECT_ROOT=$PROJECT_ROOT"
  echo "TEAM_AI_DIRECTIVES=$TEAM_AI_DIRECTIVES"
  echo "BRANCH=$BRANCH"
  echo "ADLC_BRANCH=$ADLC_BRANCH"
  echo "ADLC_WORKTREE=$ADLC_WORKTREE"
  echo "CDR_DRAFTS_DIR=$CDR_DRAFTS_DIR"
  echo "CDR_INDEX_FILE=$CDR_INDEX_FILE"
  echo "REPORTS_DIR=$REPORTS_DIR"
  echo "SESSIONS_DIR=$SESSIONS_DIR"
  echo "PROJECTS_DIR=$PROJECTS_DIR"
  echo "CONFIDENCE_FILE=$CONFIDENCE_FILE"
  echo "MEMORY_ROOT=$MEMORY_ROOT"
  echo "LOCAL_CDR_DRAFTS_DIR=$LOCAL_CDR_DRAFTS_DIR"
  echo "PROJECT_CDR_DIR=$PROJECT_CDR_DIR"
}

output_json() {
  resolve_team_levelup_paths >/dev/null
  local upstream_json upstream_count
  upstream_json="$(list_upstream_candidates "$PROJECT_CDR_DIR")"
  upstream_count="$(printf '%s' "$upstream_json" | jq 'length')"
  jq -n -c \
    --arg repo_root "$PROJECT_ROOT" \
    --arg team_ai_directives "$TEAM_AI_DIRECTIVES" \
    --arg branch "$BRANCH" \
    --arg adlc_branch "$ADLC_BRANCH" \
    --arg adlc_worktree "$ADLC_WORKTREE" \
    --arg local_cdr_drafts_dir "$LOCAL_CDR_DRAFTS_DIR" \
    --arg project_cdr_dir "$PROJECT_CDR_DIR" \
    --argjson upstream_candidates "$upstream_count" \
    '{"REPO_ROOT":$repo_root,"TEAM_AI_DIRECTIVES":$team_ai_directives,"BRANCH":$branch,"ADLC_BRANCH":$adlc_branch,"ADLC_WORKTREE":$adlc_worktree,"LOCAL_CDR_DRAFTS_DIR":$local_cdr_drafts_dir,"PROJECT_CDR_DIR":$project_cdr_dir,"UPSTREAM_CANDIDATES":$upstream_candidates}'
}

###############################################################################
# 2. ADLC ORPHAN BRANCH MANAGEMENT
###############################################################################

ensure_adlc_branch() {
  local td="${1:-$TEAM_AI_DIRECTIVES}"
  if ! git -C "$td" show-ref --verify --quiet "refs/heads/$ADLC_BRANCH"; then
    git -C "$td" branch --orphan "$ADLC_BRANCH"
    git -C "$td" worktree add "$ADLC_WORKTREE" "$ADLC_BRANCH" 2>/dev/null
    mkdir -p "$ADLC_WORKTREE/drafts/cdr" "$ADLC_WORKTREE/reports/sessions" "$ADLC_WORKTREE/reports/projects"
    git -C "$ADLC_WORKTREE" add -A
    git -C "$ADLC_WORKTREE" commit --allow-empty -m "Initialize adlc orphan branch"
    git -C "$ADLC_WORKTREE" push origin "$ADLC_BRANCH" 2>/dev/null || true
    git -C "$td" worktree remove "$ADLC_WORKTREE" 2>/dev/null || true
  fi
}

###############################################################################
# 3. CDR SLUG MINTING (SLUG-ONLY, REJECTS NUMERIC IDS)
###############################################################################

slugify() {
  local title="$1"
  local slug
  # 1. Lowercase
  slug=$(printf '%s' "$title" | tr '[:upper:]' '[:lower:]')
  # 2. ASCII-fold (ignore errors)
  if command -v iconv >/dev/null 2>&1; then
    slug=$(printf '%s' "$slug" | iconv -t ascii//TRANSLIT 2>/dev/null || printf '%s' "$slug")
  fi
  # 3-6. Sanitize, Collapse, Trim, Truncate
  slug=$(printf '%s' "$slug" | sed 's/[^a-z0-9]/-/g' | sed 's/-\{2,\}/-/g' | sed 's/^-//; s/-$//' | cut -c 1-60 | sed 's/-$//')

  if [[ -z "$slug" ]]; then
    return 1
  fi
  printf '%s' "$slug"
}

mint_cdr_slug() {
  local title="${1:-}"
  local namespace="${2:-}"
  local td="${3:-${TEAM_AI_DIRECTIVES:-}}"

  if [[ -z "$title" ]]; then
    echo "ERROR: title is required to mint a CDR slug" >&2
    return 1
  fi

  local slug
  slug=$(slugify "$title") || {
    echo "ERROR: cannot mint slug from empty or non-alphanumeric title" >&2
    return 1
  }

  # Strip redundant leading cdr- for numeric check and CDR- prefix mode
  local core="${slug#cdr-}"
  if [[ -z "$core" ]] || [[ ! "$core" =~ [a-z] ]]; then
    echo "ERROR: numeric CDR IDs are forbidden; provide a descriptive slug title" >&2
    return 1
  fi

  local mode="cdr"
  local candidate=""
  local base_core=""
  if [[ -z "$namespace" || "$namespace" == "CDR" || "$namespace" == "cdr" ]]; then
    mode="cdr"
    # Keep total "CDR-<slug>" <= 60 characters (4 chars for "CDR-" + up to 56 chars)
    base_core="$(printf '%s' "$core" | cut -c 1-56 | sed 's/-$//')"
    candidate="CDR-${base_core}"
  else
    mode="legacy"
    candidate="${namespace}-${slug}"
    if [[ "$namespace" == "constitution" && "$slug" == "constitution" ]]; then
      candidate="constitution"
    fi
  fi

  # Ensure local/project dirs are resolved even when sourced directly without resolve_team_levelup_paths
  if [[ -z "${LOCAL_CDR_DRAFTS_DIR:-}" || -z "${PROJECT_CDR_DIR:-}" ]]; then
    _tl_resolve_base_dirs
  fi

  # Collect existing slugs from local drafts, project memory, directives adlc branch, and context_modules/
  local local_drafts=""
  if [[ -d "$LOCAL_CDR_DRAFTS_DIR" ]]; then
    local_drafts="$(find "$LOCAL_CDR_DRAFTS_DIR" -maxdepth 1 -type f -name '*.md' 2>/dev/null \
      | sed 's#.*/##; s/\.md$//' | tr '[:upper:]' '[:lower:]' || true)"
  fi

  local project_cdrs=""
  if [[ -d "$PROJECT_CDR_DIR" ]]; then
    project_cdrs="$(find "$PROJECT_CDR_DIR" -type f -name '*.md' 2>/dev/null \
      | sed 's#.*/##; s/\.md$//' | tr '[:upper:]' '[:lower:]' || true)"
  fi

  local drafts_list=""
  local published_list=""
  if [[ -n "$td" && -d "$td" ]]; then
    drafts_list="$(git -C "$td" ls-tree -r --name-only "$ADLC_BRANCH" "drafts/cdr/" 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
    local git_pub=""
    git_pub="$(git -C "$td" ls-tree -r --name-only main "context_modules/" 2>/dev/null || true)"
    local fs_pub=""
    if [[ -d "$td/context_modules" ]]; then
      fs_pub="$(find "$td/context_modules" -type f -name '*.md' 2>/dev/null || true)"
    fi
    published_list="$(printf '%s\n%s\n' "$git_pub" "$fs_pub" \
      | sed '/^$/d; s#.*/##; s/\.md$//; s/_/-/g' | tr '[:upper:]' '[:lower:]' | sort -u || true)"
  fi

  local count=1
  local final_slug="$candidate"

  while true; do
    local exists=false
    local final_lower
    final_lower="$(printf '%s' "$final_slug" | tr '[:upper:]' '[:lower:]')"

    local slug_part=""
    if [[ "$mode" == "cdr" ]]; then
      slug_part="${final_lower#cdr-}"
    else
      slug_part="${final_lower#${namespace}-}"
      if [[ "$final_lower" == "constitution" ]]; then slug_part="constitution"; fi
    fi

    # 1. Local .adlc/drafts/cdr/
    if [[ -n "$local_drafts" ]]; then
      if printf '%s\n' "$local_drafts" | grep -qxF -e "$final_lower" -e "cdr-${slug_part}" -e "$slug_part"; then
        exists=true
      fi
    fi

    # 2. Project <memory_root>/cdr/
    if [[ "$exists" == "false" && -n "$project_cdrs" ]]; then
      if printf '%s\n' "$project_cdrs" | grep -qxF -e "$final_lower" -e "cdr-${slug_part}" -e "$slug_part"; then
        exists=true
      fi
    fi

    # 3. Directives adlc branch drafts/cdr/
    if [[ "$exists" == "false" && -n "$drafts_list" ]]; then
      if printf '%s\n' "$drafts_list" | grep -qxF -e "drafts/cdr/${final_lower}.md" -e "drafts/cdr/cdr-${slug_part}.md"; then
        exists=true
      fi
    fi

    # 4. Directives context_modules/
    if [[ "$exists" == "false" && -n "$published_list" ]]; then
      if printf '%s\n' "$published_list" | grep -qxF -e "$slug_part" -e "$final_lower"; then
        exists=true
      fi
    fi

    if [[ "$exists" == "false" ]]; then
      printf '%s' "$final_slug"
      return 0
    fi

    count=$((count + 1))
    if [[ $count -gt 100 ]]; then
      echo "ERROR: could not allocate unique CDR slug after 100 attempts" >&2
      return 1
    fi

    if [[ "$mode" == "cdr" ]]; then
      local suffix="-${count}"
      local max_base=$((60 - 4 - ${#suffix}))
      local trimmed_base
      trimmed_base="$(printf '%s' "$base_core" | cut -c "1-${max_base}" | sed 's/-$//')"
      final_slug="CDR-${trimmed_base}${suffix}"
    else
      final_slug="${candidate}-${count}"
    fi
  done
}

###############################################################################
# 4. STAGE 1 LOCAL PROMOTION & STAGE 2 UPSTREAM DISCOVERY
###############################################################################

_tl_load_subsystems() {
  local mem_root="$1"
  local sub_file="$mem_root/subsystems.yml"
  [[ -f "$sub_file" ]] || return 0
  awk '
    function ltrim(s) { sub(/^[ \t]+/, "", s); return s }
    function rtrim(s) { sub(/[ \t]+$/, "", s); return s }
    function trim(s)  { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function indent_of(s,    i, n) {
      n = length(s)
      for (i = 1; i <= n; i++) if (substr(s, i, 1) != " ") return i - 1
      return n
    }
    function strip_comment(line,    i, n, ch, in_s, in_d, prev) {
      n = length(line); in_s = 0; in_d = 0
      for (i = 1; i <= n; i++) {
        ch = substr(line, i, 1)
        if (ch == "\\" && in_d) { i++; continue }
        if (ch == "\047" && !in_d) { in_s = !in_s }
        else if (ch == "\"" && !in_s) { in_d = !in_d }
        else if (ch == "#" && !in_s && !in_d) {
          prev = (i > 1) ? substr(line, i - 1, 1) : " "
          if (i == 1 || prev == " " || prev == "\t") return rtrim(substr(line, 1, i - 1))
        }
      }
      return rtrim(line)
    }
    function find_key_colon(s,    i, n, ch, in_s, in_d, db, dk, nxt) {
      n = length(s); in_s = 0; in_d = 0; db = 0; dk = 0
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "\\" && in_d) { i++; continue }
        if (ch == "\047" && !in_d) { in_s = !in_s }
        else if (ch == "\"" && !in_s) { in_d = !in_d }
        else if (!in_s && !in_d) {
          if (ch == "{") db++
          else if (ch == "}") { if (db > 0) db-- }
          else if (ch == "[") dk++
          else if (ch == "]") { if (dk > 0) dk-- }
          else if (ch == ":" && db == 0 && dk == 0) {
            if (i == n) return i
            nxt = substr(s, i + 1, 1)
            if (nxt == " " || nxt == "\t") return i
          }
        }
      }
      return 0
    }
    function split_top_level(s, out,    i, n, ch, in_s, in_d, db, dk, buf, cnt) {
      delete out
      n = length(s); in_s = 0; in_d = 0; db = 0; dk = 0; buf = ""; cnt = 0
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "\\" && in_d && i < n) { buf = buf ch substr(s, i + 1, 1); i++; continue }
        if (ch == "\047" && !in_d) { in_s = !in_s; buf = buf ch }
        else if (ch == "\"" && !in_s) { in_d = !in_d; buf = buf ch }
        else if (!in_s && !in_d) {
          if (ch == "{") { db++; buf = buf ch }
          else if (ch == "}") { if (db > 0) db--; buf = buf ch }
          else if (ch == "[") { dk++; buf = buf ch }
          else if (ch == "]") { if (dk > 0) dk--; buf = buf ch }
          else if (ch == "," && db == 0 && dk == 0) { cnt++; out[cnt] = buf; buf = "" }
          else buf = buf ch
        } else buf = buf ch
      }
      cnt++; out[cnt] = buf
      return cnt
    }
    function unquote(raw,    v, n) {
      v = trim(raw); n = length(v)
      if (n >= 2 && ((substr(v,1,1)=="\"" && substr(v,n,1)=="\"") || (substr(v,1,1)=="\047" && substr(v,n,1)=="\047"))) {
        return substr(v, 2, n - 2)
      }
      return v
    }
    function parse_flow_map(raw, map_out,    v, n, inner, parts, cnt, i, e, ci, kr, vr) {
      delete map_out
      v = trim(raw); n = length(v)
      if (n < 2 || substr(v, 1, 1) != "{" || substr(v, n, 1) != "}") return 0
      inner = trim(substr(v, 2, n - 2))
      if (inner == "") return 1
      cnt = split_top_level(inner, parts)
      for (i = 1; i <= cnt; i++) {
        e = trim(parts[i])
        if (e == "") continue
        ci = find_key_colon(e)
        if (ci == 0) ci = index(e, ":")
        if (ci == 0) continue
        kr = unquote(substr(e, 1, ci - 1))
        vr = unquote(substr(e, ci + 1))
        map_out[kr] = vr
      }
      return 1
    }
    function emit_item(ad,    fmap, nm, sc, sk, sv) {
      ad = trim(ad)
      if (ad == "") return
      if (substr(ad, 1, 1) == "{") {
        parse_flow_map(ad, fmap)
        nm = ("name" in fmap ? fmap["name"] : ("slug" in fmap ? fmap["slug"] : ("id" in fmap ? fmap["id"] : "")))
        if (nm != "" && !(nm in SEEN)) { SEEN[nm] = 1; print nm }
        return
      }
      sc = find_key_colon(ad)
      if (sc > 0) {
        sk = unquote(substr(ad, 1, sc - 1))
        sv = unquote(substr(ad, sc + 1))
        if ((sk == "name" || sk == "slug" || sk == "id") && sv != "" && !(sv in SEEN)) { SEEN[sv] = 1; print sv }
      } else {
        nm = unquote(ad)
        if (nm != "" && !(nm in SEEN)) { SEEN[nm] = 1; print nm }
      }
    }
    {
      line = $0; sub(/\r$/, "", line)
      if (NR == 1) sub(/^\xef\xbb\xbf/, "", line)
      L[NR] = line; TOTAL = NR
    }
    END {
      has_sub = 0; in_sub = 0; is_list = 0; map_ind = ""
      for (i = 1; i <= TOTAL; i++) {
        rl = strip_comment(L[i])
        if (trim(rl) == "") continue
        ci = indent_of(L[i])
        st = substr(rl, ci + 1)
        cpos = find_key_colon(st)
        if (ci == 0 && cpos > 0 && unquote(substr(st, 1, cpos - 1)) == "subsystems") {
          has_sub = 1
          vr = trim(substr(st, cpos + 1))
          if (substr(vr, 1, 1) == "[" && substr(vr, length(vr), 1) == "]") {
            inner = trim(substr(vr, 2, length(vr) - 2))
            if (inner != "") {
              n = split_top_level(inner, parts)
              for (j = 1; j <= n; j++) emit_item(parts[j])
            }
            exit 0
          }
          in_sub = 1
          continue
        }
        if (has_sub && in_sub) {
          if (ci == 0 && substr(st, 1, 2) != "- " && st != "-") break
          if (substr(st, 1, 2) == "- ") {
            is_list = 1
            emit_item(substr(st, 3))
          } else if (cpos > 0) {
            sk = unquote(substr(st, 1, cpos - 1))
            sv = unquote(substr(st, cpos + 1))
            if (is_list) {
              if ((sk == "name" || sk == "slug" || sk == "id") && sv != "" && !(sv in SEEN)) { SEEN[sv] = 1; print sv }
            } else {
              if (map_ind == "" || ci == map_ind) {
                map_ind = ci
                if (sk != "" && !(sk in SEEN)) { SEEN[sk] = 1; print sk }
              }
            }
          }
        }
      }
      if (!has_sub) {
        for (i = 1; i <= TOTAL; i++) {
          rl = strip_comment(L[i])
          if (trim(rl) == "" || indent_of(L[i]) != 0) continue
          if (substr(rl, 1, 2) == "- ") {
            emit_item(substr(rl, 3))
          }
        }
      }
    }
  ' "$sub_file"
}

_tl_find_memory_index_sh() {
  local cand
  for cand in \
    "${ADLC_MEMORY_INDEX:-}" \
    "${PROJECT_ROOT:+$PROJECT_ROOT/.agents/skills/memory-tools/scripts/bash/memory-index.sh}" \
    ".agents/skills/memory-tools/scripts/bash/memory-index.sh" \
    "${HOME:+$HOME/.agents/skills/memory-tools/scripts/bash/memory-index.sh}"; do
    if [[ -n "$cand" && -f "$cand" ]]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

_tl_normalize_cdr_frontmatter() {
  local src_file="$1"
  local sub_system="$2"
  local scope="$3"
  local verifier="$4"
  local has_explicit_verifier="$5"
  local now_utc="$6"

  # Pass dynamic values via ENVIRON (never awk -v) so backslashes like \n are never expanded.
  _TL_SUB="$sub_system" \
  _TL_SCOPE="$scope" \
  _TL_VER="$verifier" \
  _TL_EXPLICIT_VER="$has_explicit_verifier" \
  _TL_NOW="$now_utc" \
  awk '
    function ltrim(s) { sub(/^[ \t]+/, "", s); return s }
    function rtrim(s) { sub(/[ \t]+$/, "", s); return s }
    function trim(s)  { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function indent_of(s,    i, n) {
      n = length(s)
      for (i = 1; i <= n; i++) if (substr(s, i, 1) != " ") return i - 1
      return n
    }
    function strip_comment(line,    i, n, ch, in_s, in_d, prev) {
      n = length(line); in_s = 0; in_d = 0
      for (i = 1; i <= n; i++) {
        ch = substr(line, i, 1)
        if (ch == "\\" && in_d) { i++; continue }
        if (ch == "\047" && !in_d) { in_s = !in_s }
        else if (ch == "\"" && !in_s) { in_d = !in_d }
        else if (ch == "#" && !in_s && !in_d) {
          prev = (i > 1) ? substr(line, i - 1, 1) : " "
          if (i == 1 || prev == " " || prev == "\t") return rtrim(substr(line, 1, i - 1))
        }
      }
      return rtrim(line)
    }
    function yesc(s,    i, n, c, out) {
      n = length(s); out = ""
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\") out = out "\\\\"
        else if (c == "\"") out = out "\\\""
        else out = out c
      }
      return out
    }
    function split_flow_items(s, out,    i, n, ch, in_s, in_d, db, dk, buf, cnt) {
      delete out
      n = length(s); in_s = 0; in_d = 0; db = 0; dk = 0; buf = ""; cnt = 0
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "\\" && in_d && i < n) { buf = buf ch substr(s, i + 1, 1); i++; continue }
        if (ch == "\047" && !in_d) { in_s = !in_s; buf = buf ch }
        else if (ch == "\"" && !in_s) { in_d = !in_d; buf = buf ch }
        else if (!in_s && !in_d) {
          if (ch == "{") { db++; buf = buf ch }
          else if (ch == "}") { if (db > 0) db--; buf = buf ch }
          else if (ch == "[") { dk++; buf = buf ch }
          else if (ch == "]") { if (dk > 0) dk--; buf = buf ch }
          else if (ch == "," && db == 0 && dk == 0) { cnt++; out[cnt] = buf; buf = "" }
          else buf = buf ch
        } else buf = buf ch
      }
      cnt++; out[cnt] = buf
      return cnt
    }
    BEGIN {
      SUB = ENVIRON["_TL_SUB"]
      SCOPE = ENVIRON["_TL_SCOPE"]
      VER = ENVIRON["_TL_VER"]
      EXPLICIT_VER = ENVIRON["_TL_EXPLICIT_VER"]
      NOW = ENVIRON["_TL_NOW"]
    }
    {
      line = $0; sub(/\r$/, "", line)
      if (NR == 1) sub(/^\xef\xbb\xbf/, "", line)
      L[NR] = line; N = NR
    }
    END {
      ver_entry = "  - { by: \"" yesc(VER) "\", at: \"" yesc(NOW) "\" }"
      has_fm = 0; fm_end = 0
      if (N >= 2 && L[1] ~ /^---[ \t]*$/) {
        for (i = 2; i <= N; i++) {
          if (L[i] ~ /^(---|\.\.\.)[ \t]*$/) { has_fm = 1; fm_end = i; break }
        }
      }

      if (!has_fm) {
        print "---"
        print "type: CDR"
        print "status: stable"
        print "x-adlc-sub-system: " SUB
        print "x-adlc-scope: " SCOPE
        print "verified:"
        print ver_entry
        print "---"
        for (i = 1; i <= N; i++) print L[i]
        exit 0
      }

      seen_type = 0; seen_status = 0; seen_sub = 0; seen_scope = 0; seen_ver = 0
      print "---"
      i = 2
      while (i < fm_end) {
        line = L[i]
        ci = indent_of(line)
        rl = strip_comment(line)
        if (ci == 0 && rl ~ /^[A-Za-z0-9_-]+:/) {
          cpos = index(rl, ":")
          key = substr(rl, 1, cpos - 1)
          val = trim(substr(rl, cpos + 1))

          if (key == "type") {
            print "type: CDR"
            seen_type = 1
            i++
            continue
          }
          if (key == "status") {
            print "status: stable"
            seen_status = 1
            i++
            continue
          }
          if (key == "x-adlc-sub-system") {
            print "x-adlc-sub-system: " SUB
            seen_sub = 1
            i++
            continue
          }
          if (key == "x-adlc-scope") {
            print "x-adlc-scope: " SCOPE
            seen_scope = 1
            i++
            continue
          }
          if (key == "verified") {
            seen_ver = 1
            print "verified:"
            if (val == "") {
              item_cnt = 0
              i++
              while (i < fm_end) {
                nline = L[i]
                nci = indent_of(nline)
                nrl = trim(strip_comment(nline))
                if (nrl == "") { i++; continue }
                if (nci == 0 && substr(nrl, 1, 2) != "- " && nrl != "-") break
                print nline
                item_cnt++
                i++
              }
              if (EXPLICIT_VER == "1" || item_cnt == 0) {
                print ver_entry
              }
              continue
            } else if (substr(val, 1, 1) == "[" && substr(val, length(val), 1) == "]") {
              inner = trim(substr(val, 2, length(val) - 2))
              item_cnt = 0
              if (inner != "") {
                fc = split_flow_items(inner, flist)
                for (fi = 1; fi <= fc; fi++) {
                  fe = trim(flist[fi])
                  if (fe != "") {
                    print "  - " fe
                    item_cnt++
                  }
                }
              }
              if (EXPLICIT_VER == "1" || item_cnt == 0) {
                print ver_entry
              }
              i++
              continue
            } else {
              # Legacy bare scalar (e.g. verified: 2026-12-01) -> normalize to OKF v0.3 list
              print ver_entry
              i++
              continue
            }
          }
        }
        print line
        i++
      }

      if (!seen_type)   print "type: CDR"
      if (!seen_status) print "status: stable"
      if (!seen_sub)    print "x-adlc-sub-system: " SUB
      if (!seen_scope)  print "x-adlc-scope: " SCOPE
      if (!seen_ver) {
        print "verified:"
        print ver_entry
      }
      print "---"
      for (i = fm_end + 1; i <= N; i++) print L[i]
    }
  ' "$src_file"
}

promote_local_cdr() {
  local draft_file=""
  local sub_system=""
  local scope=""
  local verifier=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --draft|--promote-local)
        if [[ $# -lt 2 ]]; then
          echo "ERROR: $1 requires a value" >&2
          return 2
        fi
        draft_file="$2"
        shift 2
        ;;
      --sub-system)
        if [[ $# -lt 2 ]]; then
          echo "ERROR: $1 requires a value" >&2
          return 2
        fi
        sub_system="$2"
        shift 2
        ;;
      --scope)
        if [[ $# -lt 2 ]]; then
          echo "ERROR: $1 requires a value" >&2
          return 2
        fi
        scope="$2"
        shift 2
        ;;
      --verifier)
        if [[ $# -lt 2 ]]; then
          echo "ERROR: $1 requires a value" >&2
          return 2
        fi
        verifier="$2"
        shift 2
        ;;
      *)
        if [[ -z "$draft_file" && "$1" != --* ]]; then
          draft_file="$1"
          shift
        else
          echo "ERROR: unknown argument to --promote-local: $1" >&2
          return 2
        fi
        ;;
    esac
  done

  if [[ -z "$draft_file" ]]; then
    echo "ERROR: --promote-local requires a draft file path" >&2
    return 1
  fi
  if [[ ! -f "$draft_file" ]]; then
    echo "ERROR: draft file not found: $draft_file" >&2
    return 1
  fi
  if [[ -z "$sub_system" ]]; then
    echo "ERROR: --sub-system is required" >&2
    return 1
  fi
  if [[ ! "$sub_system" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; then
    echo "ERROR: invalid --sub-system name: $sub_system" >&2
    return 1
  fi
  if [[ "$scope" != "project" && "$scope" != "org-candidate" ]]; then
    echo "ERROR: --scope must be 'project' or 'org-candidate' (got '${scope:-empty}')" >&2
    return 1
  fi
  if [[ "$verifier" == *$'\n'* || "$verifier" == *$'\r'* ]]; then
    echo "ERROR: --verifier must not contain newline or carriage-return characters" >&2
    return 1
  fi
  local now_utc="${ADLC_NOW_UTC:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
  if [[ "$now_utc" == *$'\n'* || "$now_utc" == *$'\r'* ]]; then
    echo "ERROR: ADLC_NOW_UTC must not contain newline or carriage-return characters" >&2
    return 1
  fi

  local fname stem slug
  fname="$(basename -- "$draft_file")"
  if [[ ! "$fname" =~ ^CDR-[a-z0-9][a-z0-9-]*\.md$ ]]; then
    echo "ERROR: draft filename must be slug-only CDR-<slug>.md (got '$fname')" >&2
    return 1
  fi
  stem="${fname%.md}"
  slug="${stem#CDR-}"
  if [[ ! "$slug" =~ [a-z] ]]; then
    echo "ERROR: numeric CDR filenames are forbidden; use a descriptive slug (got '$fname')" >&2
    return 1
  fi
  if [[ ${#slug} -gt 60 ]]; then
    echo "ERROR: CDR slug exceeds 60 characters: $fname" >&2
    return 1
  fi
  if [[ "$slug" =~ ^lightweight-[a-z0-9-]*draft || "$slug" =~ ^promoted-from- || "$slug" =~ ^placeholder- ]]; then
    echo "ERROR: boilerplate CDR slug is forbidden: $fname" >&2
    return 1
  fi

  _tl_resolve_base_dirs

  # Validate sub-system against subsystems.yml when declared
  if [[ -f "$MEMORY_ROOT/subsystems.yml" ]]; then
    local declared_subs
    declared_subs="$(_tl_load_subsystems "$MEMORY_ROOT")"
    if [[ -n "$declared_subs" ]]; then
      if ! printf '%s\n' "$declared_subs" | grep -qxF "$sub_system"; then
        echo "ERROR: sub-system '$sub_system' is not declared in $MEMORY_ROOT/subsystems.yml" >&2
        return 1
      fi
    fi
  fi

  local dest_dir="$PROJECT_CDR_DIR/$sub_system"
  local dest_file="$dest_dir/$fname"
  if [[ -e "$dest_file" ]]; then
    echo "ERROR: destination CDR already exists: $dest_file" >&2
    return 1
  fi

  local has_explicit_ver="0"
  local effective_ver="process:team-levelup"
  if [[ -n "$verifier" ]]; then
    has_explicit_ver="1"
    effective_ver="$verifier"
  fi

  mkdir -p "$dest_dir"
  local tmp_file
  tmp_file="$(mktemp "$dest_dir/.${fname}.XXXXXX")"
  if ! _tl_normalize_cdr_frontmatter "$draft_file" "$sub_system" "$scope" "$effective_ver" "$has_explicit_ver" "$now_utc" > "$tmp_file"; then
    rm -f "$tmp_file"
    return 1
  fi
  chmod 0644 "$tmp_file"
  mv -f "$tmp_file" "$dest_file"
  rm -f "$draft_file"

  local reindexed=false
  local mem_idx=""
  if mem_idx="$(_tl_find_memory_index_sh)"; then
    if bash "$mem_idx" --root "$MEMORY_ROOT" --family cdr >/dev/null 2>&1; then
      reindexed=true
    fi
  fi

  if command -v jq >/dev/null 2>&1; then
    jq -n -c \
      --arg promoted "$dest_file" \
      --arg id "$stem" \
      --arg sub_system "$sub_system" \
      --arg scope "$scope" \
      --argjson reindexed "$reindexed" \
      '{"promoted":$promoted,"id":$id,"sub_system":$sub_system,"scope":$scope,"reindexed":$reindexed}'
  else
    echo "$dest_file"
  fi
}

list_upstream_candidates() {
  if [[ -z "${PROJECT_CDR_DIR:-}" || -z "${PROJECT_ROOT:-}" ]]; then
    _tl_resolve_base_dirs
  fi
  local cdr_dir="${1:-$PROJECT_CDR_DIR}"

  if ! command -v jq >/dev/null 2>&1; then
    echo "ERROR: jq is required but not installed (https://jqlang.github.io/jq/download/)" >&2
    return 1
  fi

  if [[ ! -d "$cdr_dir" ]]; then
    echo "[]"
    return 0
  fi

  local cdr_dir_canon
  cdr_dir_canon="$(_tl_abs_dir "$cdr_dir")"
  if [[ -z "$cdr_dir_canon" ]]; then
    echo "[]"
    return 0
  fi
  [[ "$cdr_dir_canon" != "/" ]] && cdr_dir_canon="${cdr_dir_canon%/}"

  local proj_root_canon="$PROJECT_ROOT"
  if [[ -n "$proj_root_canon" && -d "$proj_root_canon" ]]; then
    proj_root_canon="$(_tl_abs_dir "$proj_root_canon")"
  fi
  [[ "$proj_root_canon" != "/" ]] && proj_root_canon="${proj_root_canon%/}"

  local files_list
  files_list="$(find "$cdr_dir_canon" -type f -name '*.md' 2>/dev/null | LC_ALL=C sort || true)"
  if [[ -z "$files_list" ]]; then
    echo "[]"
    return 0
  fi

  printf '%s\n' "$files_list" | _TL_PROJ_ROOT="$proj_root_canon" _TL_CDR_DIR="$cdr_dir_canon" awk '
    function ltrim(s) { sub(/^[ \t]+/, "", s); return s }
    function rtrim(s) { sub(/[ \t]+$/, "", s); return s }
    function trim(s)  { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function indent_of(s,    i, n) {
      n = length(s)
      for (i = 1; i <= n; i++) if (substr(s, i, 1) != " ") return i - 1
      return n
    }
    function strip_comment(line,    i, n, ch, in_s, in_d, prev) {
      n = length(line); in_s = 0; in_d = 0
      for (i = 1; i <= n; i++) {
        ch = substr(line, i, 1)
        if (ch == "\\" && in_d) { i++; continue }
        if (ch == "\047" && !in_d) { in_s = !in_s }
        else if (ch == "\"" && !in_s) { in_d = !in_d }
        else if (ch == "#" && !in_s && !in_d) {
          prev = (i > 1) ? substr(line, i - 1, 1) : " "
          if (i == 1 || prev == " " || prev == "\t") return rtrim(substr(line, 1, i - 1))
        }
      }
      return rtrim(line)
    }
    function unescape_dq(s,    i, n, ch, nxt, out) {
      n = length(s); out = ""
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "\\" && i < n) {
          nxt = substr(s, i + 1, 1)
          if (nxt == "\"") out = out "\""
          else if (nxt == "\\") out = out "\\"
          else if (nxt == "n") out = out " "
          else if (nxt == "t") out = out " "
          else out = out "\\" nxt
          i++
        } else out = out ch
      }
      return out
    }
    function unquote(raw,    v, n) {
      v = trim(raw); n = length(v)
      if (n >= 2 && substr(v,1,1) == "\"" && substr(v,n,1) == "\"") return unescape_dq(substr(v, 2, n - 2))
      if (n >= 2 && substr(v,1,1) == "\047" && substr(v,n,1) == "\047") {
        v = substr(v, 2, n - 2); gsub(/\047\047/, "\047", v); return v
      }
      if (v == "null" || v == "Null" || v == "NULL" || v == "~") return ""
      return v
    }
    function clean_tsv(s) {
      gsub(/[\t\r\n]+/, " ", s)
      return s
    }
    BEGIN {
      PROJ_ROOT = ENVIRON["_TL_PROJ_ROOT"]
      CDR_DIR = ENVIRON["_TL_CDR_DIR"]
      split("deprecated superseded archived rejected obsolete withdrawn retired", as, " ")
      for (i in as) ARCH[as[i]] = 1
      split("index.md cdr.md log.md memory.md readme.md", sk, " ")
      for (i in sk) SKIP_NAME[sk[i]] = 1
    }
    {
      fp = $0
      if (fp == "") next
      # Skip hidden paths and index/meta files
      rel_cdr = fp
      if (substr(rel_cdr, 1, length(CDR_DIR) + 1) == CDR_DIR "/") rel_cdr = substr(rel_cdr, length(CDR_DIR) + 2)
      np = split(rel_cdr, parts, "/")
      skip = 0
      for (pi = 1; pi <= np; pi++) if (substr(parts[pi], 1, 1) == ".") { skip = 1; break }
      if (skip) next
      bn = tolower(parts[np])
      if (bn in SKIP_NAME) next

      n = 0
      while ((getline line < fp) > 0) {
        sub(/\r$/, "", line)
        if (n == 0) sub(/^\xef\xbb\xbf/, "", line)
        n++; L[n] = line
      }
      close(fp)

      has_fm = 0; fm_end = 0
      if (n >= 2 && L[1] ~ /^---[ \t]*$/) {
        for (i = 2; i <= n; i++) if (L[i] ~ /^(---|\.\.\.)[ \t]*$/) { has_fm = 1; fm_end = i; break }
      }
      if (!has_fm) next

      delete FM
      is_upstreamed = 0
      for (i = 2; i < fm_end; i++) {
        if (indent_of(L[i]) != 0) continue
        rl = strip_comment(L[i])
        if (rl !~ /^[A-Za-z0-9_-]+:/) continue
        cpos = index(rl, ":")
        k = substr(rl, 1, cpos - 1)
        raw_v = trim(substr(rl, cpos + 1))
        val = unquote(raw_v)
        FM[k] = val
        if (k == "x-adlc-upstreamed") {
          lv = tolower(val)
          if (raw_v != "") {
            if (lv != "" && lv != "false" && lv != "no" && lv != "0") is_upstreamed = 1
          } else {
            # Check for indented block beneath x-adlc-upstreamed:
            for (j = i + 1; j < fm_end; j++) {
              nrl = strip_comment(L[j])
              if (trim(nrl) == "") continue
              if (indent_of(L[j]) > 0) is_upstreamed = 1
              break
            }
          }
        }
      }

      if (tolower(("x-adlc-scope" in FM) ? FM["x-adlc-scope"] : "") != "org-candidate") next
      if (is_upstreamed) next

      raw_st = tolower(("status" in FM) ? FM["status"] : "")
      sup_by = ("superseded_by" in FM && FM["superseded_by"] != "") ? FM["superseded_by"] : (("superseded-by" in FM) ? FM["superseded-by"] : "")
      if ((raw_st in ARCH) || sup_by != "") next

      fname = parts[np]
      stem = fname; sub(/\.md$/, "", stem)
      rec_id = ("id" in FM && FM["id"] != "") ? FM["id"] : stem

      first_h1 = ""
      for (i = fm_end + 1; i <= n; i++) {
        if (L[i] ~ /^#[ \t]+/) {
          first_h1 = L[i]; sub(/^#[ \t]+/, "", first_h1); first_h1 = rtrim(first_h1); break
        }
      }
      title = ("title" in FM && FM["title"] != "") ? FM["title"] : (first_h1 != "" ? first_h1 : rec_id)
      dir_sub = (np > 1) ? parts[1] : ""
      sub_sys = ("x-adlc-sub-system" in FM && FM["x-adlc-sub-system"] != "") ? FM["x-adlc-sub-system"] : (("sub_system" in FM && FM["sub_system"] != "") ? FM["sub_system"] : dir_sub)
      st_out = ("status" in FM && FM["status"] != "") ? FM["status"] : "stable"
      use_when = ("x-adlc-use-when" in FM && FM["x-adlc-use-when"] != "") ? FM["x-adlc-use-when"] : (("use_when" in FM && FM["use_when"] != "") ? FM["use_when"] : (("description" in FM) ? FM["description"] : ""))

      disp = fp
      if (PROJ_ROOT != "" && substr(disp, 1, length(PROJ_ROOT) + 1) == PROJ_ROOT "/") {
        disp = substr(disp, length(PROJ_ROOT) + 2)
      }

      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", \
        clean_tsv(rec_id), clean_tsv(title), clean_tsv(disp), \
        clean_tsv(sub_sys), "org-candidate", clean_tsv(st_out), clean_tsv(use_when)
    }
  ' | jq -R -s -c '
    split("\n")
    | map(select(length > 0) | split("\t") | {
        id: .[0],
        title: .[1],
        path: .[2],
        sub_system: .[3],
        scope: .[4],
        status: .[5],
        use_when: .[6]
      })
  '
}

###############################################################################
# 5. ADLC BRANCH READ/WRITE
###############################################################################

read_adlc_file() {
  local td="${1:-$TEAM_AI_DIRECTIVES}"
  local path="$2"
  git -C "$td" show "${ADLC_BRANCH}:${path}" 2>/dev/null || echo ""
}

write_adlc_file() {
  local td="${1:-$TEAM_AI_DIRECTIVES}"
  local path="$2"
  local content="$3"
  git -C "$td" worktree add "$ADLC_WORKTREE" "$ADLC_BRANCH" 2>/dev/null || git -C "$td" worktree add --force "$ADLC_WORKTREE" "$ADLC_BRANCH"
  mkdir -p "$(dirname "$ADLC_WORKTREE/$path")"
  echo "$content" > "$ADLC_WORKTREE/$path"
  git -C "$ADLC_WORKTREE" add "$path"
  git -C "$ADLC_WORKTREE" commit -m "team-levelup: update $path"
  git -C "$ADLC_WORKTREE" push origin "$ADLC_BRANCH" 2>/dev/null || true
  git -C "$td" worktree remove "$ADLC_WORKTREE" 2>/dev/null || true
}

###############################################################################
# 6. CDR INDEX GENERATION (ADLC ORPHAN BRANCH)
###############################################################################

regenerate_cdr_index() {
  local td="${1:-$TEAM_AI_DIRECTIVES}"
  local index_path="drafts/cdr/cdr.md"

  local today
  today=$(date +%Y-%m-%d)

  local entries=""
  local count=0

  for f in $(git -C "$td" ls-tree --name-only "$ADLC_BRANCH" "drafts/cdr/" 2>/dev/null | sort); do
    [[ "$f" == *.md ]] || continue
    local id target type status created verified age descriptor
    id=$(basename "$f" .md)
    local content
    content=$(read_adlc_file "$td" "$f")
    target=$(echo "$content" | grep -m1 '^### Target Module:' | sed 's/^### Target Module:[[:space:]]*//' | sed 's/`//g' | head -c 40 || true)
    type=$(echo "$content" | grep -m1 '^### Context Type:' | sed 's/^### Context Type:[[:space:]]*//' | head -c 20 || true)
    status=$(echo "$content" | grep -m1 '^### Status:' | sed 's/^### Status:[[:space:]]*//' | sed 's/\*\*//g' | head -c 12 || true)
    created=$(echo "$content" | grep -m1 '^### Date:' | sed 's/^### Date:[[:space:]]*//' | head -c 10 || true)
    verified=$(echo "$content" | grep -m1 '^verified:' | sed 's/verified:[[:space:]]*//' | head -c 10 || true)
    age=$(echo "$content" | grep -m1 '^age_days:' | sed 's/age_days:[[:space:]]*//' | head -c 5 || true)
    descriptor=$(echo "$content" | grep -m1 '^### Descriptor:' | sed 's/^### Descriptor:[[:space:]]*//' | head -c 60 || true)

    [[ -z "$created" ]] && created="$today"
    [[ -z "$verified" ]] && verified="-"
    [[ -z "$age" ]] && age="-"

    entries="${entries}| ${id} | ${target:- } | ${type:- } | ${status:-Discovered} | ${created} | ${verified} | ${age} | ${descriptor:- } |
"
    count=$((count + 1))
  done

  local index_content
  index_content=$(cat << EOF
# Context Directive Records

Context Directive Records (CDRs) track proposed and accepted contributions to team-ai-directives.

## CDR Index

| ID | Target Module | Type | Status | Created | Verified | Age | Descriptor |
|----|---------------|------|--------|---------|----------|-----|------------|
${entries}
**Stats**: ${count} entries | Last Updated: ${today}
EOF
)

  write_adlc_file "$td" "$index_path" "$index_content"
  echo "$index_path"
}

###############################################################################
# 7. SIGNAL GATE VALIDATION
###############################################################################

signal_gate() {
  local file="$1"
  local reasons=()

  if grep -qi 'project-specific\|only applies to this project\|single project' "$file" 2>/dev/null; then
    reasons+=("project-specific")
  fi
  if grep -qi 'duplicate of\|overlaps with existing\|already in team-ai-directives' "$file" 2>/dev/null; then
    reasons+=("duplicate")
  fi
  if ! grep -Eq '(src/|lib/|test/|docs/|commit|file)' "$file" 2>/dev/null; then
    reasons+=("no evidence")
  fi
  if grep -qi 'low value\|nice-to-have\|minor convenience' "$file" 2>/dev/null; then
    reasons+=("low value")
  fi

  if [[ ${#reasons[@]} -gt 0 ]]; then
    echo "SKIP: ${reasons[*]}"
    return 1
  fi

  echo "PASS"
  return 0
}

###############################################################################
# CLI ENTRY (only when executed directly, never when sourced)
###############################################################################

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  case "${1:-}" in
    --json)
      output_json
      ;;
    --mint-cdr)
      # usage: --mint-cdr "Title" [namespace] [DIR]
      resolve_team_levelup_paths >/dev/null
      mint_cdr_slug "${2:-}" "${3:-}" "${4:-}"
      ;;
    --promote-local)
      shift
      promote_local_cdr "$@"
      ;;
    --list-upstream)
      _tl_resolve_base_dirs
      list_upstream_candidates "$PROJECT_CDR_DIR"
      ;;
    --index)
      resolve_team_levelup_paths >/dev/null
      regenerate_cdr_index "${2:-}"
      ;;
    --signal-gate)
      if [[ -z "${2:-}" ]]; then
        echo "ERROR: --signal-gate requires a file path" >&2
        exit 1
      fi
      signal_gate "$2"
      ;;
    "")
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      exit 2
      ;;
  esac
fi
