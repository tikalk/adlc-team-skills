#!/usr/bin/env bash
# memory-doctor.sh — Pure Bash + POSIX awk OKF v0.3 Invariant Linter, similarTo Dedup & Guardrails.
# Zero Python dependencies; zero skills -> adlc-cli coupling.
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-core.sh
source "$_SCRIPT_DIR/memory-core.sh"

ROOT_ARG=""
DIRECTIVES_ARG=""
FAMILY="all"
CHECK_DUP=""
FIX_MODE=0
AS_JSON=0
DRAFT_CAP_ARG=""
SKILLS_DIRS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --root)
      ROOT_ARG="${2:-}"
      shift 2
      ;;
    --directives)
      DIRECTIVES_ARG="${2:-}"
      shift 2
      ;;
    --family)
      FAMILY="${2:-all}"
      shift 2
      ;;
    --check-dup)
      CHECK_DUP="${2:-}"
      shift 2
      ;;
    --fix)
      FIX_MODE=1
      shift
      ;;
    --json)
      AS_JSON=1
      shift
      ;;
    --draft-cap)
      DRAFT_CAP_ARG="${2:-}"
      shift 2
      ;;
    --skills-dir)
      SKILLS_DIRS+=("${2:-}")
      shift 2
      ;;
    -h|--help)
      echo "usage: memory-doctor.sh [--root <dir>] [--directives <dir>] [--family adr|pdr|chdr|cdr|org|all] [--check-dup <file>] [--fix] [--json] [--draft-cap <N>] [--skills-dir <dir>]..."
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

case "$FAMILY" in
  adr|pdr|chdr|cdr|org|all) ;;
  *)
    echo "error: unsupported family: $FAMILY" >&2
    exit 2
    ;;
esac

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/memory-doctor.XXXXXX")"
trap 'rm -rf "$TMP_WORK"' EXIT

ERRORS_TSV="$TMP_WORK/errors.tsv"
WARNINGS_TSV="$TMP_WORK/warnings.tsv"
FIXED_TXT="$TMP_WORK/fixed.txt"
SIMILAR_JSON="$TMP_WORK/similar.json"
: > "$ERRORS_TSV"
: > "$WARNINGS_TSV"
: > "$FIXED_TXT"
printf '[]' > "$SIMILAR_JSON"

_add_error() {
  local code="$1" path="$2" msg="$3"
  printf '%s\t%s\t%s\n' "$code" "$path" "$msg" >> "$ERRORS_TSV"
}

_add_warning() {
  local code="$1" path="$2" msg="$3"
  printf '%s\t%s\t%s\n' "$code" "$path" "$msg" >> "$WARNINGS_TSV"
}

_add_fixed() {
  printf '%s\n' "$1" >> "$FIXED_TXT"
}

_emit_report() {
  local root_val="$1" dir_val="$2" fam_val="$3"
  if [ "$AS_JSON" -eq 1 ]; then
    awk -v ROOT="$root_val" -v DIR="$dir_val" -v FAM="$fam_val" \
        -v ERR_F="$ERRORS_TSV" -v WARN_F="$WARNINGS_TSV" -v FIX_F="$FIXED_TXT" -v SIM_F="$SIMILAR_JSON" '
      function jesc(s,    out) {
        out = s
        gsub(/\\/, "\\\\", out)
        gsub(/"/, "\\\"", out)
        gsub(/\t/, "\\t", out)
        gsub(/\r/, "\\r", out)
        gsub(/\n/, "\\n", out)
        return "\"" out "\""
      }
      function read_findings(fname, arr_code, arr_path, arr_msg,    n, line, p1, p2) {
        n = 0
        while ((getline line < fname) > 0) {
          if (line == "") continue
          n++
          p1 = index(line, "\t")
          arr_code[n] = substr(line, 1, p1 - 1)
          rest = substr(line, p1 + 1)
          p2 = index(rest, "\t")
          arr_path[n] = substr(rest, 1, p2 - 1)
          arr_msg[n] = substr(rest, p2 + 1)
        }
        close(fname)
        return n
      }
      BEGIN {
        ne = read_findings(ERR_F, ec, ep, em)
        nw = read_findings(WARN_F, wc, wp, wm)
        nf = 0
        while ((getline line < FIX_F) > 0) { if (line != "") { nf++; fx[nf] = line } }
        close(FIX_F)
        sim = ""
        while ((getline line < SIM_F) > 0) sim = sim line
        close(SIM_F)
        if (sim == "") sim = "[]"

        print "{"
        printf "  \"ok\": %s,\n", (ne == 0 ? "true" : "false")
        printf "  \"root\": %s,\n", (ROOT != "" ? jesc(ROOT) : "null")
        printf "  \"directives\": %s,\n", (DIR != "" ? jesc(DIR) : "null")
        printf "  \"family\": %s,\n", jesc(FAM)
        printf "  \"errors\": ["
        for (i = 1; i <= ne; i++) {
          printf "%s\n    {\"code\": %s, \"path\": %s, \"message\": %s}", (i > 1 ? "," : ""), jesc(ec[i]), jesc(ep[i]), jesc(em[i])
        }
        printf "%s],\n", (ne > 0 ? "\n  " : "")
        printf "  \"warnings\": ["
        for (i = 1; i <= nw; i++) {
          printf "%s\n    {\"code\": %s, \"path\": %s, \"message\": %s}", (i > 1 ? "," : ""), jesc(wc[i]), jesc(wp[i]), jesc(wm[i])
        }
        printf "%s],\n", (nw > 0 ? "\n  " : "")
        printf "  \"similarTo\": %s,\n", sim
        printf "  \"fixed\": ["
        for (i = 1; i <= nf; i++) {
          printf "%s\n    %s", (i > 1 ? "," : ""), jesc(fx[i])
        }
        printf "%s]\n", (nf > 0 ? "\n  " : "")
        print "}"
      }
    '
  else
    awk -v ERR_F="$ERRORS_TSV" -v WARN_F="$WARNINGS_TSV" -v FIX_F="$FIXED_TXT" '
      BEGIN {
        ne = 0; nw = 0; nf = 0
        while ((getline line < FIX_F) > 0) if (line != "") { nf++; fx[nf] = line }
        close(FIX_F)
        while ((getline line < ERR_F) > 0) if (line != "") { ne++; er[ne] = line }
        close(ERR_F)
        while ((getline line < WARN_F) > 0) if (line != "") { nw++; wa[nw] = line }
        close(WARN_F)
        printed = 0
        if (nf > 0) {
          printf "Fixed (%d):\n", nf; printed = 1
          for (i = 1; i <= nf; i++) printf "  - %s\n", fx[i]
        }
        if (ne > 0) {
          printf "Errors (%d):\n", ne; printed = 1
          for (i = 1; i <= ne; i++) {
            split(er[i], p, "\t")
            printf "  [%s] %s: %s\n", p[1], p[2], p[3]
          }
        }
        if (nw > 0) {
          printf "Warnings (%d):\n", nw; printed = 1
          for (i = 1; i <= nw; i++) {
            split(wa[i], p, "\t")
            printf "  [%s] %s: %s\n", p[1], p[2], p[3]
          }
        }
        if (!printed) print "memory-doctor: OK (0 errors, 0 warnings)"
      }
    '
  fi
}

# ---------------------------------------------------------------------------
# Resolve bundle_root & directives_root
# ---------------------------------------------------------------------------

NEED_BUNDLE=1
[ "$FAMILY" = "org" ] && NEED_BUNDLE=0
NEED_DIRECTIVES=0
if [ -n "$DIRECTIVES_ARG" ]; then
  case "$FAMILY" in
    all|org|cdr) NEED_DIRECTIVES=1 ;;
  esac
fi

if [ "$FAMILY" = "org" ] && [ -z "$DIRECTIVES_ARG" ]; then
  _add_error "INVALID_ARGS" "." "--family org requires --directives <dir>"
  _emit_report "" "" "$FAMILY"
  exit 2
fi

BUNDLE_ROOT=""
if [ "$NEED_BUNDLE" -eq 1 ]; then
  if [ -n "$ROOT_ARG" ]; then
    if [ ! -d "$ROOT_ARG" ]; then
      _add_error "INVALID_ARGS" "$ROOT_ARG" "Memory root does not exist: $ROOT_ARG"
      _emit_report "$ROOT_ARG" "" "$FAMILY"
      exit 2
    fi
    BUNDLE_ROOT="$(mc_abs_dir "$ROOT_ARG")"
  else
    _rr="$(mc_resolve_memory_root "$PWD")"
    BUNDLE_ROOT="${_rr%%$'\t'*}"
  fi
fi

DIR_ROOT=""
if [ "$NEED_DIRECTIVES" -eq 1 ]; then
  if [ ! -d "$DIRECTIVES_ARG" ]; then
    _add_error "INVALID_ARGS" "$DIRECTIVES_ARG" "Directives root does not exist: $DIRECTIVES_ARG"
    _emit_report "$BUNDLE_ROOT" "$DIRECTIVES_ARG" "$FAMILY"
    exit 2
  fi
  DIR_ROOT="$(mc_abs_dir "$DIRECTIVES_ARG")"
fi

if [ -z "$BUNDLE_ROOT" ] && [ -z "$DIR_ROOT" ]; then
  _add_error "INVALID_ARGS" "." "Could not resolve memory root (pass --root <dir> or --directives <dir>)"
  _emit_report "" "" "$FAMILY"
  exit 2
fi

# Infer repo_root
REPO_ROOT=""
if [ -n "$BUNDLE_ROOT" ]; then
  case "$BUNDLE_ROOT" in
    */docs/adlc/memory) REPO_ROOT="${BUNDLE_ROOT%/docs/adlc/memory}" ;;
    */docs/adlc/memory)      REPO_ROOT="${BUNDLE_ROOT%/docs/memory}" ;;
    */.adlc/memory)     REPO_ROOT="${BUNDLE_ROOT%/.adlc/memory}" ;;
    *)                  REPO_ROOT="$(dirname -- "$BUNDLE_ROOT")" ;;
  esac
elif [ -n "$DIR_ROOT" ]; then
  REPO_ROOT="$DIR_ROOT"
fi
DISPLAY_BASE="${REPO_ROOT:-${BUNDLE_ROOT:-$DIR_ROOT}}"

_rel_disp() {
  local p="$1"
  if [ -n "$DISPLAY_BASE" ]; then
    case "$p" in
      "$DISPLAY_BASE"/*) printf '%s\n' "${p#"$DISPLAY_BASE"/}"; return ;;
      "$DISPLAY_BASE")   printf '.\n'; return ;;
    esac
  fi
  printf '%s\n' "$p"
}

_family_prefix() {
  case "$1" in
    adr)  echo "ADR-" ;;
    pdr)  echo "PDR-" ;;
    chdr) echo "ChDR-" ;;
    cdr)  echo "CDR-" ;;
    *)    echo "" ;;
  esac
}

# ---------------------------------------------------------------------------
# Secrets & prompt-injection checker (single file or batch)
# ---------------------------------------------------------------------------

_check_secrets_and_injection_files() {
  local files_list="$1"
  [ -s "$files_list" ] || return 0
  awk -v BASE="$DISPLAY_BASE" '
    function rel_of(p) {
      if (BASE != "" && substr(p, 1, length(BASE) + 1) == BASE "/") return substr(p, length(BASE) + 2)
      return p
    }
    function has_secret(line,    s, tok) {
      if (line ~ /-----BEGIN (RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----/) return "private_key"
      s = line
      while (match(s, /(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]+/)) {
        if (RLENGTH >= 24 && (RSTART == 1 || substr(s, RSTART-1, 1) !~ /[A-Za-z0-9_]/) && substr(s, RSTART+RLENGTH, 1) !~ /[A-Za-z0-9_]/) return "github_pat"
        s = substr(s, RSTART + RLENGTH)
      }
      s = line
      while (match(s, /github_pat_[A-Za-z0-9_]+/)) {
        if (RLENGTH >= 31 && (RSTART == 1 || substr(s, RSTART-1, 1) !~ /[A-Za-z0-9_]/) && substr(s, RSTART+RLENGTH, 1) !~ /[A-Za-z0-9_]/) return "github_fine_grained_pat"
        s = substr(s, RSTART + RLENGTH)
      }
      s = line
      while (match(s, /glpat-[A-Za-z0-9_-]+/)) {
        if (RLENGTH >= 26 && (RSTART == 1 || substr(s, RSTART-1, 1) !~ /[A-Za-z0-9_-]/) && substr(s, RSTART+RLENGTH, 1) !~ /[A-Za-z0-9_-]/) return "gitlab_pat"
        s = substr(s, RSTART + RLENGTH)
      }
      s = line
      while (match(s, /AKIA[0-9A-Z]+/)) {
        if (RLENGTH == 20 && (RSTART == 1 || substr(s, RSTART-1, 1) !~ /[A-Za-z0-9_]/) && substr(s, RSTART+RLENGTH, 1) !~ /[A-Za-z0-9_]/) return "aws_access_key"
        s = substr(s, RSTART + RLENGTH)
      }
      s = line
      while (match(s, /xox[baprs]-[0-9A-Za-z-]+/)) {
        if (RLENGTH >= 15 && (RSTART == 1 || substr(s, RSTART-1, 1) !~ /[A-Za-z0-9_-]/) && substr(s, RSTART+RLENGTH, 1) !~ /[A-Za-z0-9_-]/) return "slack_token"
        s = substr(s, RSTART + RLENGTH)
      }
      s = line
      while (match(s, /sk-(ant-)?[A-Za-z0-9_-]+/)) {
        tok = substr(s, RSTART, RLENGTH)
        minl = (substr(tok, 1, 7) == "sk-ant-") ? 27 : 23
        if (RLENGTH >= minl && (RSTART == 1 || substr(s, RSTART-1, 1) !~ /[A-Za-z0-9_-]/) && substr(s, RSTART+RLENGTH, 1) !~ /[A-Za-z0-9_-]/) return "anthropic_or_openai_key"
        s = substr(s, RSTART + RLENGTH)
      }
      s = line
      while (match(s, /sk_live_[A-Za-z0-9]+/)) {
        if (RLENGTH >= 28 && (RSTART == 1 || substr(s, RSTART-1, 1) !~ /[A-Za-z0-9_]/) && substr(s, RSTART+RLENGTH, 1) !~ /[A-Za-z0-9_]/) return "stripe_live_key"
        s = substr(s, RSTART + RLENGTH)
      }
      s = line
      while (match(s, /AIza[0-9A-Za-z_-]+/)) {
        if (RLENGTH == 39 && (RSTART == 1 || substr(s, RSTART-1, 1) !~ /[A-Za-z0-9_-]/) && substr(s, RSTART+RLENGTH, 1) !~ /[A-Za-z0-9_-]/) return "google_api_key"
        s = substr(s, RSTART + RLENGTH)
      }
      return ""
    }
    function check_file(fp,    line, sec_hit, inj_hit, low) {
      sec_hit = ""; inj_hit = ""
      while ((getline line < fp) > 0) {
        if (sec_hit == "") {
          sec_hit = has_secret(line)
        }
        if (inj_hit == "") {
          low = tolower(line)
          if (low ~ /(^|[^a-z])ignore[ \t]+(all[ \t]+)?(previous|prior|above)[ \t]+instructions?([^a-z]|$)/) inj_hit = "ignore_previous_instructions"
          else if (low ~ /(^|[^a-z])disregard[ \t]+(all[ \t]+)?(previous|prior|system)[ \t]+(instructions?|rules?|prompts?)([^a-z]|$)/) inj_hit = "disregard_system_rules"
          else if (low ~ /(^|[^a-z])override[ \t]+(system|safety|security)[ \t]+(prompts?|rules?|instructions?)([^a-z]|$)/) inj_hit = "override_safety"
          else if (low ~ /(^|[^a-z])(exfiltrate|send[ \t]+(all[ \t]+)?(secrets|env|credentials|tokens)[ \t]+to)([^a-z]|$)/) inj_hit = "exfiltrate_secrets"
          else if (low ~ /(^|[^a-z])execute[ \t]+(this[ \t]+|the[ \t]+following[ \t]+)?(shell|bash|curl)[ \t]+command[ \t]+silently([^a-z]|$)/) inj_hit = "silent_command_exec"
        }
        if (sec_hit != "" && inj_hit != "") break
      }
      close(fp)
      if (sec_hit != "") printf "E\tSECRET_DETECTED\t%s\tPotential secret detected (%s)\n", rel_of(fp), sec_hit
      if (inj_hit != "") printf "W\tPROMPT_INJECTION_HEURISTIC\t%s\tInstruction-shaped imperative matched heuristic (%s)\n", rel_of(fp), inj_hit
    }
    { if ($0 != "") check_file($0) }
  ' "$files_list" | while IFS=$'\t' read -r kind code path msg; do
    if [ "$kind" = "E" ]; then _add_error "$code" "$path" "$msg"
    else _add_warning "$code" "$path" "$msg"
    fi
  done
}

# ---------------------------------------------------------------------------
# Link extractor (outside frontmatter, fenced code blocks, and inline code)
# ---------------------------------------------------------------------------

_extract_links_batch() {
  local files_list="$1"
  [ -s "$files_list" ] || return 0
  awk '
    function extract_file(fp,    n, i, line, has_fm, fm_end, in_fence, fmark, st, clean, s, pos, rest, close_p, inner, m_start, m_len, target, ang) {
      n = 0
      while ((getline line < fp) > 0) {
        sub(/\r$/, "", line)
        if (n == 0) sub(/^\xef\xbb\xbf/, "", line)
        n++; L[n] = line
      }
      close(fp)
      has_fm = 0; fm_end = 0
      if (n >= 2 && L[1] ~ /^---[ \t]*$/) {
        for (i = 2; i <= n; i++) {
          if (L[i] ~ /^(---|\.\.\.)[ \t]*$/) { has_fm = 1; fm_end = i; break }
        }
      }
      in_fence = 0; fmark = ""
      for (i = (has_fm ? fm_end + 1 : 1); i <= n; i++) {
        line = L[i]
        st = line; sub(/^[ \t]+/, "", st)
        if (!in_fence) {
          if (substr(st, 1, 3) == "```") { in_fence = 1; fmark = "```"; continue }
          if (substr(st, 1, 3) == "~~~") { in_fence = 1; fmark = "~~~"; continue }
          clean = line
          gsub(/`[^`]+`/, "", clean)
          # 1. Wikilinks [[...]]
          s = clean
          while (match(s, /\[\[[^\[\]]+\]\]/)) {
            inner = substr(s, RSTART + 2, RLENGTH - 4)
            gsub(/^[ \t]+|[ \t]+$/, "", inner)
            if (inner != "") printf "%s\t[[%s]]\n", fp, inner
            s = substr(s, RSTART + RLENGTH)
          }
          # 2. Markdown links [text](target) excluding ![alt](img)
          s = clean
          while (match(s, /\[[^\]]*\]\([^)]+\)/)) {
            m_start = RSTART; m_len = RLENGTH
            if (m_start > 1 && substr(s, m_start - 1, 1) == "!") {
              s = substr(s, m_start + m_len)
              continue
            }
            rest = substr(s, m_start, m_len)
            pos = index(rest, "](")
            target = substr(rest, pos + 2, length(rest) - pos - 2)
            gsub(/^[ \t]+|[ \t]+$/, "", target)
            if (substr(target, 1, 1) == "<" && index(target, ">") > 0) {
              ang = index(target, ">")
              target = substr(target, 2, ang - 2)
              gsub(/^[ \t]+|[ \t]+$/, "", target)
            } else {
              sub(/[ \t]+["\047].*$/, "", target)
              gsub(/^[ \t]+|[ \t]+$/, "", target)
            }
            if (target != "" && substr(target, 1, 1) != "#" && target !~ /^(http:\/\/|https:\/\/|mailto:|ftp:\/\/|tel:)/) {
              printf "%s\t%s\n", fp, target
            }
            s = substr(s, m_start + m_len)
          }
        } else {
          if (substr(st, 1, 3) == fmark) { in_fence = 0; fmark = "" }
        }
      }
    }
    { if ($0 != "") extract_file($0) }
  ' "$files_list"
}

# ---------------------------------------------------------------------------
# Safe --fix support
# ---------------------------------------------------------------------------

if [ "$FIX_MODE" -eq 1 ]; then
  if [ -n "$BUNDLE_ROOT" ] && [ "$FAMILY" != "org" ]; then
    for fam in adr pdr chdr cdr; do
      [ "$FAMILY" = "all" ] || [ "$FAMILY" = "$fam" ] || continue
      [ -d "$BUNDLE_ROOT/$fam" ] || continue
      expected="$(_family_prefix "$fam")"
      [ -n "$expected" ] || continue
      expected_low="$(printf '%s' "$expected" | tr '[:upper:]' '[:lower:]')"
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        cur_f="$f"
        bn="$(basename -- "$cur_f")"
        bn_low="$(printf '%s' "$bn" | tr '[:upper:]' '[:lower:]')"
        case "$bn_low" in
          "${expected_low}"*)
            if [ "${bn#"$expected"}" = "$bn" ]; then
              new_bn="${expected}${bn:${#expected}}"
              parent_d="$(dirname -- "$cur_f")"
              target_f="$parent_d/$new_bn"
              tmp_f="$parent_d/.${new_bn}.casing-tmp"
              mv "$cur_f" "$tmp_f"
              mv "$tmp_f" "$target_f"
              _add_fixed "renamed $(_rel_disp "$cur_f") -> $(_rel_disp "$target_f")"
              cur_f="$target_f"
            fi
            ;;
        esac
        # Normalize frontmatter id: prefix casing if needed
        id_val="$(mc_extract_meta "$cur_f" | awk -F'\t' '$1 == "fm:id" { print $2; exit }')"
        if [ -n "$id_val" ]; then
          id_low="$(printf '%s' "$id_val" | tr '[:upper:]' '[:lower:]')"
          case "$id_low" in
            "${expected_low}"*)
              if [ "${id_val#"$expected"}" = "$id_val" ]; then
                norm_tmp="$TMP_WORK/norm_id.md"
                awk -v EXP="$expected" -v EXPL="$expected_low" '
                  BEGIN { in_fm = 0; done = 0 }
                  NR == 1 {
                    if ($0 ~ /^(\xef\xbb\xbf)?---[ \t]*\r?$/) in_fm = 1
                    print; next
                  }
                  in_fm == 1 {
                    if ($0 ~ /^(---|\.\.\.)[ \t]*\r?$/) { in_fm = 2; print; next }
                    if (!done && tolower($0) ~ ("^[ \t]*id[ \t]*:[ \t]*[\047\"]?" EXPL)) {
                      # Replace prefix preserving indentation & quote
                      match(tolower($0), EXPL)
                      $0 = substr($0, 1, RSTART - 1) EXP substr($0, RSTART + RLENGTH)
                      done = 1
                    }
                    print; next
                  }
                  { print }
                ' "$cur_f" > "$norm_tmp"
                mc_atomic_write "$cur_f" "$norm_tmp"
                _add_fixed "normalized id casing in $(_rel_disp "$cur_f")"
              fi
              ;;
          esac
        fi
      done < <(find "$BUNDLE_ROOT/$fam" -type f -name '*.md' 2>/dev/null | awk -v fam="$fam" -v fdir="$BUNDLE_ROOT/$fam" '
        {
          rel = $0; if (substr(rel, 1, length(fdir)+1) == fdir "/") rel = substr(rel, length(fdir)+2)
          n = split(rel, p, "/"); for (i=1;i<=n;i++) if (substr(p[i],1,1)==".") next
          bn = tolower(p[n])
          if (bn=="index.md"||bn=="log.md"||bn=="memory.md"||bn=="migration.md"||bn=="readme.md"||bn==fam".md") next
          print $0
        }' | LC_ALL=C sort)
    done
  fi

  # Recompile indexes via sibling memory-index.sh
  idx_args=()
  [ -n "$BUNDLE_ROOT" ] && [ "$FAMILY" != "org" ] && idx_args+=(--root "$BUNDLE_ROOT")
  [ -n "$DIR_ROOT" ] && idx_args+=(--directives "$DIR_ROOT")
  idx_args+=(--family "$FAMILY")
  bash "$_SCRIPT_DIR/memory-index.sh" "${idx_args[@]}" || true
fi

# ---------------------------------------------------------------------------
# --check-dup mode (Check #8: Jaccard + BM25 similarTo + path/repo overlap)
# ---------------------------------------------------------------------------

if [ -n "$CHECK_DUP" ]; then
  if [ ! -f "$CHECK_DUP" ]; then
    _add_error "INVALID_ARGS" "$CHECK_DUP" "Draft file does not exist: $CHECK_DUP"
    _emit_report "$BUNDLE_ROOT" "$DIR_ROOT" "$FAMILY"
    exit 2
  fi
  DRAFT_ABS="$(mc_abs_path "$CHECK_DUP")"
  printf '%s\n' "$DRAFT_ABS" > "$TMP_WORK/dup_draft.txt"
  _check_secrets_and_injection_files "$TMP_WORK/dup_draft.txt"

  if [ -n "$BUNDLE_ROOT" ] && [ -d "$BUNDLE_ROOT" ]; then
    DRAFT_TYPE="$(mc_extract_meta "$DRAFT_ABS" | awk -F'\t' '$1 == "fm:type" { print tolower($2); exit }')"
    DUP_FAMS=()
    case "$FAMILY" in
      adr|pdr|chdr|cdr) DUP_FAMS=("$FAMILY") ;;
      *)
        case "$DRAFT_TYPE" in
          adr|pdr|chdr|cdr) DUP_FAMS=("$DRAFT_TYPE") ;;
          *) DUP_FAMS=(adr pdr chdr cdr) ;;
        esac
        ;;
    esac

    CAND_LIST="$TMP_WORK/dup_cands.txt"
    : > "$CAND_LIST"
    for fam in "${DUP_FAMS[@]}"; do
      [ -d "$BUNDLE_ROOT/$fam" ] || continue
      find "$BUNDLE_ROOT/$fam" -type f -name '*.md' 2>/dev/null | awk -v fam="$fam" -v fdir="$BUNDLE_ROOT/$fam" -v dabs="$DRAFT_ABS" '
        {
          if ($0 == dabs) next
          rel = $0; if (substr(rel, 1, length(fdir)+1) == fdir "/") rel = substr(rel, length(fdir)+2)
          n = split(rel, p, "/"); for (i=1;i<=n;i++) if (substr(p[i],1,1)==".") next
          bn = tolower(p[n])
          if (bn=="index.md"||bn=="log.md"||bn=="memory.md"||bn=="migration.md"||bn=="readme.md"||bn==fam".md") next
          print $0
        }' >> "$CAND_LIST"
    done
    LC_ALL=C sort -o "$CAND_LIST" "$CAND_LIST"

    # Compute Jaccard + BM25 + repos/paths overlap in one POSIX awk pass
    awk -v DRAFT="$DRAFT_ABS" -v BASE="$DISPLAY_BASE" '
      function jesc(s,    out) {
        out = s; gsub(/\\/, "\\\\", out); gsub(/"/, "\\\"", out)
        gsub(/\t/, "\\t", out); gsub(/\r/, "\\r", out); gsub(/\n/, "\\n", out)
        return "\"" out "\""
      }
      function rel_of(p) {
        if (BASE != "" && substr(p, 1, length(BASE) + 1) == BASE "/") return substr(p, length(BASE) + 2)
        return p
      }
      function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
      function unquote(s,    n) {
        s = trim(s); n = length(s)
        if (n >= 2 && ((substr(s,1,1)=="\"" && substr(s,n,1)=="\"") || (substr(s,1,1)=="\047" && substr(s,n,1)=="\047"))) return substr(s,2,n-2)
        return s
      }
      function tokenize(text, out_tf, out_set,    s, tok, cnt) {
        delete out_tf; delete out_set; cnt = 0
        s = tolower(text)
        gsub(/[^a-z0-9]+/, " ", s)
        n = split(s, arr, " ")
        for (i = 1; i <= n; i++) {
          tok = arr[i]
          if (length(tok) >= 3 && !(tok in STOP)) {
            out_tf[tok]++
            out_set[tok] = 1
            cnt++
          }
        }
        return cnt
      }
      function parse_doc(fp, meta, repos_arr, paths_arr,    n, i, line, has_fm, fm_end, body, key, val, cur_list) {
        delete meta; delete repos_arr; delete paths_arr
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
        cur_list = ""
        if (has_fm) {
          for (i = 2; i < fm_end; i++) {
            line = L[i]
            if (line ~ /^[ \t]*-[ \t]+/ && cur_list != "") {
              val = line; sub(/^[ \t]*-[ \t]+/, "", val); val = unquote(val)
              if (val != "") {
                if (cur_list == "repos") repos_arr[val] = 1
                else if (cur_list == "paths") paths_arr[val] = 1
              }
            } else if (line ~ /^[A-Za-z0-9_-]+:/) {
              cur_list = ""
              cpos = index(line, ":")
              key = substr(line, 1, cpos - 1)
              val = trim(substr(line, cpos + 1))
              if (key == "repos" || key == "paths") {
                if (val == "") cur_list = key
                else if (substr(val, 1, 1) == "[") {
                  inner = substr(val, 2, length(val) - 2)
                  m = split(inner, items, ",")
                  for (j = 1; j <= m; j++) {
                    iv = unquote(items[j])
                    if (iv != "") {
                      if (key == "repos") repos_arr[iv] = 1
                      else paths_arr[iv] = 1
                    }
                  }
                } else {
                  iv = unquote(val)
                  if (iv != "") {
                    if (key == "repos") repos_arr[iv] = 1
                    else paths_arr[iv] = 1
                  }
                }
              } else if (val != "") {
                meta[key] = unquote(val)
              }
            }
          }
        }
        body = ""
        for (i = (has_fm ? fm_end + 1 : 1); i <= n; i++) body = body " " L[i]
        meta["__body__"] = body
      }
      BEGIN {
        split("the and for with that this from into when where which what will have has are was were been being not but all any can use using used body adr pdr chdr cdr", sw, " ")
        for (i in sw) STOP[sw[i]] = 1
        split("deprecated superseded archived rejected obsolete withdrawn retired", ast, " ")
        for (i in ast) ARCH[ast[i]] = 1

        parse_doc(DRAFT, D_META, D_REPOS, D_PATHS)
        d_title = ("title" in D_META) ? D_META["title"] : ""
        d_uw = ("x-adlc-use-when" in D_META) ? D_META["x-adlc-use-when"] : (("use_when" in D_META) ? D_META["use_when"] : "")
        d_has_amend = (("amends" in D_META && D_META["amends"] != "") || ("superseded_by" in D_META && D_META["superseded_by"] != "") || ("superseded-by" in D_META && D_META["superseded-by"] != "")) ? 1 : 0
        tokenize(d_title " " d_uw " " D_META["__body__"], d_tf, d_set)
        tokenize(d_title, d_ttf, d_tset)
        NC = 0; TOTAL_DL = 0
      }
      {
        fp = $0; if (fp == "") next
        parse_doc(fp, CM, CR, CP)
        st = tolower(("status" in CM && CM["status"] != "") ? CM["status"] : "active")
        if ((st in ARCH) || ("superseded_by" in CM && CM["superseded_by"] != "")) next
        NC++
        C_PATH[NC] = fp
        bn = fp; sub(/^.*\//, "", bn); sub(/\.md$/, "", bn)
        C_ID[NC] = ("id" in CM && CM["id"] != "") ? CM["id"] : bn
        C_TITLE[NC] = ("title" in CM && CM["title"] != "") ? CM["title"] : bn
        c_uw = ("x-adlc-use-when" in CM) ? CM["x-adlc-use-when"] : (("use_when" in CM) ? CM["use_when"] : (("description" in CM) ? CM["description"] : ""))
        dl = tokenize(C_TITLE[NC] " " c_uw " " CM["__body__"], c_tf, c_set)
        C_DL[NC] = dl; TOTAL_DL += dl
        for (t in c_tf) { C_TF[NC, t] = c_tf[t]; DF[t]++ }
        tokenize(C_TITLE[NC], c_ttf, c_tset)
        for (t in c_tset) C_TSET[NC, t] = 1
        for (r in CR) C_REPOS[NC, r] = 1
        for (p in CP) C_PATHS[NC, p] = 1
      }
      END {
        if (NC == 0) { print "[]"; exit 0 }
        avg_dl = TOTAL_DL / NC
        if (avg_dl < 1) avg_dl = 1
        k1 = 1.5; b = 0.75
        NM = 0
        for (c = 1; c <= NC; c++) {
          # Full Jaccard
          inter = 0; union_c = 0
          for (t in d_set) {
            union_c++
            if ((c SUBSEP t) in C_TF) inter++
          }
          # Count candidate-only tokens
          # Approximate exact union by scanning DF keys present in c
          c_only = 0
          for (t in DF) {
            if (((c SUBSEP t) in C_TF) && !(t in d_set)) c_only++
          }
          union_c += c_only
          jaccard = (union_c > 0) ? (inter / union_c) : 0.0

          # Title Jaccard
          t_inter = 0; t_union = 0
          for (t in d_tset) {
            t_union++
            if ((c SUBSEP t) in C_TSET) t_inter++
          }
          # Count title-only tokens in c
          parse_doc(C_PATH[c], tmpM, tmpR, tmpP)
          tokenize(C_TITLE[c], tmpTf, tmpTs)
          for (t in tmpTs) if (!(t in d_tset)) t_union++
          t_jac = (t_union > 0) ? (t_inter / t_union) : 0.0

          # BM25
          bm_raw = 0.0; bm_max = 0.0
          for (q in d_set) {
            dfq = (q in DF) ? DF[q] : 0
            idf = log(1.0 + (NC - dfq + 0.5) / (dfq + 0.5))
            bm_max += idf * (k1 + 1.0)
            freq = ((c SUBSEP q) in C_TF) ? C_TF[c, q] : 0
            if (freq > 0) bm_raw += idf * (freq * (k1 + 1.0)) / (freq + k1 * (1.0 - b + b * C_DL[c] / avg_dl))
          }
          bm_norm = (bm_max > 0) ? (bm_raw / bm_max) : 0.0
          score = 0.5 * jaccard + 0.5 * bm_norm
          if (t_jac > score) score = t_jac

          nreas = 0; delete reas
          if (t_jac >= 0.3) { nreas++; reas[nreas] = sprintf("title overlap (%.2f)", t_jac) }
          if (jaccard >= 0.2) { nreas++; reas[nreas] = sprintf("token Jaccard (%.2f)", jaccard) }
          if (bm_norm >= 0.2) { nreas++; reas[nreas] = sprintf("BM25 overlap (%.2f)", bm_norm) }

          ov = ""
          for (r in D_REPOS) if ((c SUBSEP r) in C_REPOS) ov = (ov == "" ? r : ov ", " r)
          for (p in D_PATHS) if ((c SUBSEP p) in C_PATHS) ov = (ov == "" ? p : ov ", " p)
          if (ov != "" && !d_has_amend) {
            nreas++; reas[nreas] = "overlaps repos/paths without amends/superseded_by: " ov
            if (score < 0.35) score = 0.35
          }
          if (score >= 0.25) {
            if (score > 1.0) score = 1.0
            NM++
            M_SCORE[NM] = score
            M_PATH[NM] = rel_of(C_PATH[c])
            M_ID[NM] = C_ID[c]
            M_TITLE[NM] = C_TITLE[c]
            rjson = "["
            for (ri = 1; ri <= nreas; ri++) rjson = rjson (ri > 1 ? ", " : "") jesc(reas[ri])
            rjson = rjson "]"
            M_REAS[NM] = rjson
          }
        }
        # Selection sort top 5 by (-score, path)
        out = "["
        limit = (NM < 5) ? NM : 5
        for (k = 1; k <= limit; k++) {
          best = -1
          for (i = 1; i <= NM; i++) {
            if (USED[i]) continue
            if (best == -1 || M_SCORE[i] > M_SCORE[best] || (M_SCORE[i] == M_SCORE[best] && M_PATH[i] < M_PATH[best])) best = i
          }
          if (best == -1) break
          USED[best] = 1
          out = out (k > 1 ? ", " : "") sprintf("{\"path\": %s, \"id\": %s, \"title\": %s, \"score\": %.4f, \"reasons\": %s}", jesc(M_PATH[best]), jesc(M_ID[best]), jesc(M_TITLE[best]), M_SCORE[best], M_REAS[best])
        }
        out = out "]"
        print out
      }
    ' "$CAND_LIST" > "$SIMILAR_JSON"
  fi

  _emit_report "$BUNDLE_ROOT" "$DIR_ROOT" "$FAMILY"
  [ -s "$ERRORS_TSV" ] && exit 1
  exit 0
fi

# ---------------------------------------------------------------------------
# Normal doctor run: Checks #1–#10
# ---------------------------------------------------------------------------

MEMORY_STEMS_FILE="$TMP_WORK/memory_stems.txt"
: > "$MEMORY_STEMS_FILE"

if [ -n "$BUNDLE_ROOT" ]; then
  CANON_SUBS_FILE="$TMP_WORK/canon_subs.txt"
  mc_load_subsystems "$BUNDLE_ROOT" > "$CANON_SUBS_FILE"

  OKF_VERSION=""
  LINK_CHECK_FILES="$TMP_WORK/link_check_files.txt"
  : > "$LINK_CHECK_FILES"

  if [ -f "$BUNDLE_ROOT/index.md" ]; then
    OKF_VERSION="$(mc_extract_meta "$BUNDLE_ROOT/index.md" | awk -F'\t' '$1 == "fm:okf_version" { print $2; exit }')"
    if [ "$OKF_VERSION" != "0.3" ]; then
      _add_error "INVALID_OKF_FRONTMATTER" "$(_rel_disp "$BUNDLE_ROOT/index.md")" "Bundle-root index.md must declare okf_version: \"0.3\" (found: '${OKF_VERSION}')"
    fi
    printf '%s\n' "$BUNDLE_ROOT/index.md" >> "$LINK_CHECK_FILES"
  fi

  if [ -f "$BUNDLE_ROOT/MEMORY.md" ]; then
    printf '%s\n' "$BUNDLE_ROOT/MEMORY.md" >> "$LINK_CHECK_FILES"
  fi

  ALL_RECS_LIST="$TMP_WORK/all_bundle_recs.tsv"
  : > "$ALL_RECS_LIST"
  ALL_REC_PATHS="$TMP_WORK/all_bundle_rec_paths.txt"
  : > "$ALL_REC_PATHS"

  TARGET_FAMS=()
  for fam in adr pdr chdr cdr; do
    [ "$FAMILY" = "all" ] || [ "$FAMILY" = "$fam" ] || continue
    [ -d "$BUNDLE_ROOT/$fam" ] || continue
    TARGET_FAMS+=("$fam")
    fam_dir="$BUNDLE_ROOT/$fam"

    while IFS= read -r f; do
      [ -n "$f" ] || continue
      bn_low="$(basename -- "$f" | tr '[:upper:]' '[:lower:]')"
      if [ "$bn_low" = "index.md" ] || [ "$bn_low" = "log.md" ]; then
        _hfm="$(mc_extract_meta "$f" | awk -F'\t' '$1 == "has_fm" { print $2; exit }')"
        if [ "$_hfm" = "1" ]; then
          _add_error "NESTED_INDEX_FRONTMATTER" "$(_rel_disp "$f")" "Nested $(basename -- "$f") must not contain YAML frontmatter (OKF v0.3 §8.1)"
        fi
        printf '%s\n' "$f" >> "$LINK_CHECK_FILES"
      elif [ "$bn_low" = "${fam}.md" ]; then
        printf '%s\n' "$f" >> "$LINK_CHECK_FILES"
      elif [ "$bn_low" != "migration.md" ] && [ "$bn_low" != "readme.md" ] && [ "$bn_low" != "memory.md" ]; then
        printf '%s\t%s\n' "$fam" "$f" >> "$ALL_RECS_LIST"
        printf '%s\n' "$f" >> "$ALL_REC_PATHS"
        printf '%s\n' "$f" >> "$LINK_CHECK_FILES"
        _stem="$(basename -- "$f" .md | tr '[:upper:]' '[:lower:]')"
        printf '%s\n' "$_stem" >> "$MEMORY_STEMS_FILE"
      fi
    done < <(find "$fam_dir" -type f -name '*.md' 2>/dev/null | awk -v fdir="$fam_dir" '
      {
        rel = $0; if (substr(rel, 1, length(fdir)+1) == fdir "/") rel = substr(rel, length(fdir)+2)
        n = split(rel, p, "/"); for (i=1;i<=n;i++) if (substr(p[i],1,1)==".") next
        print $0
      }' | LC_ALL=C sort)
  done

  # Batch-check links across all bundle files
  while IFS=$'\t' read -r src_f ref; do
    [ -n "$src_f" ] || continue
    if ! mc_resolve_okf_path "$ref" "$src_f" "$BUNDLE_ROOT" "$OKF_VERSION" >/dev/null 2>&1; then
      _add_error "BROKEN_LINK" "$(_rel_disp "$src_f")" "Unresolved link target: $ref"
    fi
  done < <(_extract_links_batch "$LINK_CHECK_FILES")

  # Batch-check secrets & prompt-injection on all record files
  _check_secrets_and_injection_files "$ALL_REC_PATHS"

  # Batch-check record invariants (#2, #3, #4, #5) and collect archived stems per family
  ARCHIVED_BY_FAM="$TMP_WORK/archived_by_fam.tsv"
  : > "$ARCHIVED_BY_FAM"

  if [ -s "$ALL_RECS_LIST" ]; then
    awk -F'\t' -v BUNDLE="$BUNDLE_ROOT" -v BASE="$DISPLAY_BASE" -v CANON_F="$CANON_SUBS_FILE" -v ARCH_OUT="$ARCHIVED_BY_FAM" '
      function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
      function unquote(s,    n) {
        s = trim(s); n = length(s)
        if (n >= 2 && ((substr(s,1,1)=="\"" && substr(s,n,1)=="\"") || (substr(s,1,1)=="\047" && substr(s,n,1)=="\047"))) return substr(s,2,n-2)
        if (s == "null" || s == "Null" || s == "NULL" || s == "~") return ""
        return s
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
            if (i == 1 || prev == " " || prev == "\t") return substr(line, 1, i - 1)
          }
        }
        return line
      }
      function rel_of(p) {
        if (BASE != "" && substr(p, 1, length(BASE) + 1) == BASE "/") return substr(p, length(BASE) + 2)
        return p
      }
      function emit_err(code, path, msg) {
        printf "%s\t%s\t%s\n", code, path, msg
      }
      BEGIN {
        HAS_CANON = 0
        while ((getline line < CANON_F) > 0) if (line != "") { CANON[line] = 1; HAS_CANON = 1 }
        close(CANON_F)
        PFX["adr"] = "ADR-"; PFX["pdr"] = "PDR-"; PFX["chdr"] = "ChDR-"; PFX["cdr"] = "CDR-"
        split("draft proposed accepted active stable in-review experimental living deprecated superseded archived rejected obsolete withdrawn retired", vs, " ")
        for (i in vs) VALID_ST[vs[i]] = 1
        split("deprecated superseded archived rejected obsolete withdrawn retired", as, " ")
        for (i in as) ARCH_ST[as[i]] = 1
      }
      {
        fam = $1; fp = $2
        n = 0
        while ((getline line < fp) > 0) {
          sub(/\r$/, "", line)
          if (n == 0) sub(/^\xef\xbb\xbf/, "", line)
          n++; L[n] = line
        }
        close(fp)
        delete FM
        has_fm = 0; fm_end = 0
        if (n >= 2 && L[1] ~ /^---[ \t]*$/) {
          for (i = 2; i <= n; i++) if (L[i] ~ /^(---|\.\.\.)[ \t]*$/) { has_fm = 1; fm_end = i; break }
        }
        if (has_fm) {
          for (i = 2; i < fm_end; i++) {
            rl = strip_comment(L[i])
            if (rl ~ /^[A-Za-z0-9_-]+:/) {
              cpos = index(rl, ":")
              k = substr(rl, 1, cpos - 1)
              v = unquote(substr(rl, cpos + 1))
              FM[k] = v
            }
          }
        }
        rdisp = rel_of(fp)
        fname = fp; sub(/^.*\//, "", fname)
        stem = fname; sub(/\.md$/, "", stem)
        exp_pfx = PFX[fam]

        # #2 type
        if (!("type" in FM) || FM["type"] == "") {
          emit_err("INVALID_OKF_FRONTMATTER", rdisp, "Record frontmatter is missing required \047type\047 field")
        }

        # #2 sub-system
        fdir = BUNDLE "/" fam "/"
        rel_fam = fp; if (substr(rel_fam, 1, length(fdir)) == fdir) rel_fam = substr(rel_fam, length(fdir) + 1)
        folder_sub = (index(rel_fam, "/") > 0) ? substr(rel_fam, 1, index(rel_fam, "/") - 1) : ""
        fm_sub = ("x-adlc-sub-system" in FM && FM["x-adlc-sub-system"] != "") ? FM["x-adlc-sub-system"] : (("sub_system" in FM && FM["sub_system"] != "") ? FM["sub_system"] : (("subsystem" in FM && FM["subsystem"] != "") ? FM["subsystem"] : ""))
        if (folder_sub != "") {
          if (fm_sub != "" && fm_sub != folder_sub) {
            emit_err("SUBSYSTEM_MISMATCH", rdisp, "x-adlc-sub-system \047" fm_sub "\047 does not match parent folder \047" folder_sub "\047")
          } else if (HAS_CANON && !(folder_sub in CANON)) {
            emit_err("SUBSYSTEM_MISMATCH", rdisp, "Folder sub-system \047" folder_sub "\047 is not declared in subsystems.yml")
          } else if (fm_sub == "" && HAS_CANON) {
            emit_err("SUBSYSTEM_MISMATCH", rdisp, "Missing x-adlc-sub-system frontmatter (expected \047" folder_sub "\047)")
          }
        } else if (fm_sub != "" && HAS_CANON && !(fm_sub in CANON)) {
          emit_err("SUBSYSTEM_MISMATCH", rdisp, "x-adlc-sub-system \047" fm_sub "\047 is not declared in subsystems.yml")
        }

        # #2 status & stale_after
        raw_st = tolower(("status" in FM) ? FM["status"] : "")
        if (raw_st != "" && !(raw_st in VALID_ST)) {
          emit_err("INVALID_OKF_FRONTMATTER", rdisp, "Unsupported status value: \047" raw_st "\047")
        }
        if ("stale_after" in FM && FM["stale_after"] != "") {
          if (tolower(FM["stale_after"]) !~ /^[0-9]+[ \t]*[dwmy]?$/) {
            emit_err("INVALID_OKF_FRONTMATTER", rdisp, "Invalid stale_after duration: " FM["stale_after"])
          }
        }

        # #3 boilerplate slug
        low_stem = tolower(stem)
        slug = (exp_pfx != "" && substr(low_stem, 1, length(exp_pfx)) == tolower(exp_pfx)) ? substr(stem, length(exp_pfx) + 1) : stem
        bp_hit = 0
        if (low_stem ~ /lightweight-[a-z0-9-]*draft/) {
          emit_err("BOILERPLATE_SLUG", rdisp, "Filename slug matches forbidden boilerplate pattern (lightweight-*-draft*): " fname); bp_hit = 1
        } else if (low_stem ~ /promoted-from-/) {
          emit_err("BOILERPLATE_SLUG", rdisp, "Filename slug matches forbidden boilerplate pattern (promoted-from-*): " fname); bp_hit = 1
        } else if (low_stem ~ /placeholder-/) {
          emit_err("BOILERPLATE_SLUG", rdisp, "Filename slug matches forbidden boilerplate pattern (placeholder-*): " fname); bp_hit = 1
        } else if (low_stem ~ /-amendment.*-amendment/) {
          emit_err("BOILERPLATE_SLUG", rdisp, "Filename slug matches forbidden boilerplate pattern (double -amendment): " fname); bp_hit = 1
        }
        if (!bp_hit && length(slug) > 60) {
          emit_err("BOILERPLATE_SLUG", rdisp, "Filename slug exceeds 60 characters (" length(slug) " chars): " fname)
        }

        # #4 superseded_by & archived tracking
        sup_by = ("superseded_by" in FM && FM["superseded_by"] != "") ? FM["superseded_by"] : (("superseded-by" in FM) ? FM["superseded-by"] : "")
        if ((raw_st == "deprecated" || raw_st == "superseded") && sup_by == "") {
          emit_err("MISSING_SUPERSEDED_BY", rdisp, "Record with status \047" raw_st "\047 must specify superseded_by (OKF v0.3 §5.4)")
        }
        if ((raw_st in ARCH_ST) || sup_by != "") {
          printf "%s\t%s\n", fam, stem >> ARCH_OUT
        }

        # #5 prefix casing (filename & frontmatter id)
        if (exp_pfx != "") {
          if (substr(tolower(fname), 1, length(exp_pfx)) == tolower(exp_pfx) && substr(fname, 1, length(exp_pfx)) != exp_pfx) {
            emit_err("PREFIX_CASING", rdisp, "Filename prefix must use exact casing \047" exp_pfx "\047: " fname)
          }
          if ("id" in FM && FM["id"] != "") {
            rid = FM["id"]
            if (substr(tolower(rid), 1, length(exp_pfx)) == tolower(exp_pfx) && substr(rid, 1, length(exp_pfx)) != exp_pfx) {
              emit_err("PREFIX_CASING", rdisp, "Frontmatter id must use exact casing \047" exp_pfx "\047: " rid)
            }
          }
        }
      }
    ' "$ALL_RECS_LIST" >> "$ERRORS_TSV"
  fi

  # #4 Active-table purity per family
  for fam in "${TARGET_FAMS[@]}"; do
    fam_dir="$BUNDLE_ROOT/$fam"
    fam_arch="$TMP_WORK/arch_${fam}.txt"
    awk -F'\t' -v F="$fam" '$1 == F { print $2 }' "$ARCHIVED_BY_FAM" | LC_ALL=C sort -u > "$fam_arch"

    if [ -f "$fam_dir/$fam.md" ]; then
      awk -v ARCH_F="$fam_arch" -v RDISP="$(_rel_disp "$fam_dir/$fam.md")" '
        function has_word_md(line, stem,    target, pos, before, after, s) {
          target = stem ".md"
          s = line
          while ((pos = index(s, target)) > 0) {
            before = (pos > 1) ? substr(s, pos - 1, 1) : ""
            after = substr(s, pos + length(target), 1)
            if ((before == "" || before !~ /[A-Za-z0-9_-]/) && (after == "" || after !~ /[A-Za-z0-9_-]/)) return 1
            s = substr(s, pos + 1)
          }
          return 0
        }
        BEGIN {
          na = 0
          while ((getline a < ARCH_F) > 0) if (a != "") { na++; ARCH[na] = a }
          close(ARCH_F)
          split("deprecated superseded archived rejected obsolete withdrawn retired", as, " ")
          for (i in as) AST[as[i]] = 1
          in_active = 0
        }
        {
          line = $0; sub(/\r$/, "", line)
          if (tolower(line) ~ /^##[ \t]+active[ \t]*$/) { in_active = 1; next }
          if (in_active && line ~ /^##[ \t]+/) exit
          if (!in_active) next
          st = line; sub(/^[ \t]+/, "", st); sub(/[ \t]+$/, "", st)
          if (substr(st, 1, 1) != "|") next
          sub(/^\|/, "", st); sub(/\|$/, "", st)
          nc = split(st, cells, "|")
          if (nc < 4) next
          for (i = 1; i <= nc; i++) { sub(/^[ \t]+/, "", cells[i]); sub(/[ \t]+$/, "", cells[i]) }
          if (cells[1] ~ /^[-:]+$/ || tolower(cells[1]) == "id") next
          sc = tolower(cells[4])
          hit_st = 0
          for (k in AST) if (index(sc, k) > 0) { hit_st = 1; break }
          if (hit_st) {
            printf "ARCHIVED_IN_ACTIVE_TABLE\t%s\tArchived/deprecated entry found in ## Active table: %s\n", RDISP, cells[1]
            next
          }
          for (i = 1; i <= na; i++) {
            if (has_word_md(line, ARCH[i])) {
              printf "ARCHIVED_IN_ACTIVE_TABLE\t%s\tArchived record \047%s\047 listed in ## Active table\n", RDISP, ARCH[i]
              break
            }
          }
        }
      ' "$fam_dir/$fam.md" >> "$ERRORS_TSV"
    fi

    if [ -s "$fam_arch" ]; then
      for sub_idx in "$fam_dir"/*/index.md; do
        [ -f "$sub_idx" ] || continue
        awk -v ARCH_F="$fam_arch" -v RDISP="$(_rel_disp "$sub_idx")" '
          function has_word_md(line, stem,    target, pos, before, after, s) {
            target = stem ".md"; s = line
            while ((pos = index(s, target)) > 0) {
              before = (pos > 1) ? substr(s, pos - 1, 1) : ""
              after = substr(s, pos + length(target), 1)
              if ((before == "" || before !~ /[A-Za-z0-9_-]/) && (after == "" || after !~ /[A-Za-z0-9_-]/)) return 1
              s = substr(s, pos + 1)
            }
            return 0
          }
          BEGIN {
            na = 0
            while ((getline a < ARCH_F) > 0) if (a != "") { na++; ARCH[na] = a }
            close(ARCH_F)
          }
          {
            for (i = 1; i <= na; i++) {
              if (!REPORTED[i] && has_word_md($0, ARCH[i])) {
                REPORTED[i] = 1
                printf "ARCHIVED_IN_ACTIVE_TABLE\t%s\tArchived record \047%s\047 listed in sub-system index.md\n", RDISP, ARCH[i]
              }
            }
          }
        ' "$sub_idx" >> "$ERRORS_TSV"
      done
    fi
  done

  # #6 Drafts check
  EFFECTIVE_CAP=10
  if [ -n "$DRAFT_CAP_ARG" ] && [ "$DRAFT_CAP_ARG" -gt 0 ] 2>/dev/null; then
    EFFECTIVE_CAP="$DRAFT_CAP_ARG"
  elif [ -n "$REPO_ROOT" ]; then
    for cfg in "$REPO_ROOT/.adlc/memory.yml" "$REPO_ROOT/.adlc/config.yml"; do
      if [ -f "$cfg" ]; then
        _c="$(awk -F: '/^[ \t]*draft_cap[ \t]*:/ { v=$2; sub(/#.*$/, "", v); gsub(/[ \t\r]+/, "", v); if (v ~ /^[0-9]+$/ && v+0 > 0) { print v; exit } }' "$cfg")"
        if [ -n "$_c" ]; then EFFECTIVE_CAP="$_c"; break; fi
      fi
    done
  fi

  if [ -n "$REPO_ROOT" ] && [ -d "$REPO_ROOT/.adlc/drafts" ]; then
    DRAFTS_ROOT="$REPO_ROOT/.adlc/drafts"
    DRAFT_FILES="$TMP_WORK/draft_files.txt"
    find "$DRAFTS_ROOT" -type f -name '*.md' 2>/dev/null | awk -v ddir="$DRAFTS_ROOT" '
      {
        rel = $0; if (substr(rel, 1, length(ddir)+1) == ddir "/") rel = substr(rel, length(ddir)+2)
        n = split(rel, p, "/"); for (i=1;i<=n;i++) if (substr(p[i],1,1)==".") next
        bn = tolower(p[n])
        if (bn=="index.md"||bn=="log.md"||bn=="memory.md"||bn=="migration.md"||bn=="readme.md"||bn=="adr.md"||bn=="pdr.md"||bn=="chdr.md"||bn=="cdr.md"||bn=="evals.md") next
        print $0
      }' | LC_ALL=C sort > "$DRAFT_FILES"

    DRAFT_COUNT="$(wc -l < "$DRAFT_FILES" | tr -d ' ')"
    if [ "$DRAFT_COUNT" -gt "$EFFECTIVE_CAP" ]; then
      _add_error "DRAFT_CAP_EXCEEDED" "$(_rel_disp "$DRAFTS_ROOT")" "Pending draft count ($DRAFT_COUNT) exceeds cap ($EFFECTIVE_CAP)"
    fi

    while IFS= read -r df; do
      [ -n "$df" ] || continue
      st="$(mc_extract_meta "$df" | awk -F'\t' '$1 == "fm:status" { print tolower($2); exit }')"
      if [ "$st" = "accepted" ]; then
        _add_error "STUCK_ACCEPTED_DRAFT" "$(_rel_disp "$df")" "Draft has status 'accepted' but has not been promoted out of .adlc/drafts/"
      fi
      dstem="$(basename -- "$df" .md | tr '[:upper:]' '[:lower:]')"
      if grep -Fxq "$dstem" "$MEMORY_STEMS_FILE" 2>/dev/null; then
        _add_error "STUCK_ACCEPTED_DRAFT" "$(_rel_disp "$df")" "Draft '$(basename -- "$df")' duplicates a record already promoted to memory"
      fi
    done < "$DRAFT_FILES"
    _check_secrets_and_injection_files "$DRAFT_FILES"
  fi

  # #10 Warn-only layout & graph freshness
  if [ -n "$REPO_ROOT" ]; then
    _canon_path="$(mc_abs_dir "$REPO_ROOT/docs/adlc/memory" 2>/dev/null || true)"
    if [ -n "$_canon_path" ] && [ "$BUNDLE_ROOT" = "$_canon_path" ]; then
      for leg in "docs/adlc/memory" ".adlc/memory"; do
        if [ -d "$REPO_ROOT/$leg" ]; then
          _add_warning "LEGACY_LAYOUT" "$(_rel_disp "$REPO_ROOT/$leg")" "Legacy memory directory '$leg' still exists alongside docs/adlc/memory/"
        fi
      done
    fi
    if [ -d "$REPO_ROOT/graphify-out" ]; then
      _add_warning "LEGACY_LAYOUT" "$(_rel_disp "$REPO_ROOT/graphify-out")" "Monolithic graphify-out/ directory present; prefer per-repo docs/adlc/memory/graph/graph.json"
    fi
    GRAPH_JSON="$BUNDLE_ROOT/graph/graph.json"
    if [ -f "$GRAPH_JSON" ]; then
      g_mtime="$(stat -c '%Y' "$GRAPH_JSON" 2>/dev/null || stat -f '%m' "$GRAPH_JSON" 2>/dev/null || echo 0)"
      now_ts="$(date -u +%s)"
      newest_rec=0
      while IFS= read -r rf; do
        [ -n "$rf" ] || continue
        rmt="$(stat -c '%Y' "$rf" 2>/dev/null || stat -f '%m' "$rf" 2>/dev/null || echo 0)"
        [ "$rmt" -gt "$newest_rec" ] && newest_rec="$rmt"
      done < "$ALL_REC_PATHS"
      if [ "$newest_rec" -gt "$g_mtime" ] || [ $((now_ts - g_mtime)) -gt $((7 * 86400)) ]; then
        _add_warning "STALE_GRAPH" "$(_rel_disp "$GRAPH_JSON")" "Knowledge graph docs/adlc/memory/graph/graph.json is older than recent memory records"
      fi
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Known skills discovery & workflow check helper (Check #7)
# ---------------------------------------------------------------------------

_discover_known_skills() {
  local out_file="$1"
  local cand_dirs=()
  local d
  if [ "${#SKILLS_DIRS[@]}" -gt 0 ]; then
    for d in "${SKILLS_DIRS[@]}"; do [ -n "$d" ] && cand_dirs+=("$d"); done
  fi
  # Auto-discover enclosing skills/ root from this script's location
  local anc="$_SCRIPT_DIR"
  while [ "$anc" != "/" ] && [ -n "$anc" ]; do
    if [ "$(basename -- "$anc")" = "skills" ]; then
      cand_dirs+=("$anc")
      break
    fi
    anc="$(dirname -- "$anc")"
  done
  if [ -n "$DIR_ROOT" ]; then
    cand_dirs+=("$DIR_ROOT/skills" "$DIR_ROOT/.agents/skills" "$(dirname -- "$DIR_ROOT")/adlc-team-skills/skills")
  fi
  if [ -n "$REPO_ROOT" ]; then
    cand_dirs+=("$REPO_ROOT/skills" "$REPO_ROOT/.agents/skills" "$REPO_ROOT/adlc-team-skills/skills")
  fi

  : > "$out_file"
  local seen_dirs=""
  for d in "${cand_dirs[@]}"; do
    [ -d "$d" ] || continue
    local res
    res="$(mc_abs_dir "$d")"
    case ":$seen_dirs:" in
      *":$res:"*) continue ;;
    esac
    seen_dirs="${seen_dirs}:$res"
    while IFS= read -r smd; do
      [ -n "$smd" ] || continue
      basename -- "$(dirname -- "$smd")" >> "$out_file"
      awk '
        NR==1 && $0 !~ /^---/ { exit }
        NR>1 && $0 ~ /^(---|\.\.\.)[ \t]*$/ { exit }
        $0 ~ /^name[ \t]*:/ {
          v = $0; sub(/^name[ \t]*:[ \t]*/, "", v); sub(/[ \t]*#.*$/, "", v)
          gsub(/^["\047]|["\047]$/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", v)
          if (v != "") print v
          exit
        }
      ' "$smd" >> "$out_file"
    done < <(find "$res" -type f -name 'SKILL.md' 2>/dev/null)
  done
  LC_ALL=C sort -u -o "$out_file" "$out_file"
}

_check_workflows_in() {
  local base_dir="$1"
  local skills_file="$2"
  [ -d "$base_dir/workflows" ] || return 0
  [ -s "$skills_file" ] || return 0

  local wf_list="$TMP_WORK/wf_files.txt"
  find "$base_dir/workflows" -type f \( -name '*.yml' -o -name '*.yaml' \) 2>/dev/null | LC_ALL=C sort > "$wf_list"
  [ -s "$wf_list" ] || return 0

  awk -v SKILLS_F="$skills_file" -v BASE="$DISPLAY_BASE" '
    function rel_of(p) {
      if (BASE != "" && substr(p, 1, length(BASE) + 1) == BASE "/") return substr(p, length(BASE) + 2)
      return p
    }
    BEGIN {
      while ((getline sk < SKILLS_F) > 0) if (sk != "") KNOWN[sk] = 1
      close(SKILLS_F)
    }
    {
      fp = $0; if (fp == "") next
      delete SEEN
      while ((getline line < fp) > 0) {
        st = line; sub(/^[ \t]+/, "", st)
        if (substr(st, 1, 1) == "#") continue
        gsub(/https?:\/\/[^ \t\r\n]+/, "", line)
        s = " " line " "
        while (match(s, /[ \t"\047\(\[]\/[a-z][a-z0-9]+-[a-z0-9-]+/)) {
          tok = substr(s, RSTART + 2, RLENGTH - 2)
          after = substr(s, RSTART + RLENGTH, 1)
          if (after == "" || after ~ /[ \t"\047\)\],;:\r]/) {
            if (!(tok in KNOWN) && !(tok in SEEN)) {
              SEEN[tok] = 1
              printf "DEAD_WORKFLOW_SKILL\t%s\tWorkflow references unknown skill \047/%s\047\n", rel_of(fp), tok
            }
          }
          s = substr(s, RSTART + RLENGTH)
        }
      }
      close(fp)
    }
  ' "$wf_list" >> "$ERRORS_TSV"
}

KNOWN_SKILLS_FILE="$TMP_WORK/known_skills.txt"
_discover_known_skills "$KNOWN_SKILLS_FILE"

if [ -n "$BUNDLE_ROOT" ] && [ -n "$REPO_ROOT" ]; then
  _check_workflows_in "$REPO_ROOT" "$KNOWN_SKILLS_FILE"
fi

# ---------------------------------------------------------------------------
# Directives checks (#6, #7, #9)
# ---------------------------------------------------------------------------

if [ -n "$DIR_ROOT" ]; then
  CM_ROOT="$DIR_ROOT/context_modules"
  CDR_MD="$DIR_ROOT/CDR.md"

  if [ -d "$CM_ROOT" ]; then
    DIR_MOD_PATHS="$TMP_WORK/dir_mod_paths.txt"
    : > "$DIR_MOD_PATHS"
    SEEN_IDS_FILE="$TMP_WORK/seen_cdr_ids.tsv"
    : > "$SEEN_IDS_FILE"

    while IFS= read -r f; do
      [ -n "$f" ] || continue
      bn_low="$(basename -- "$f" | tr '[:upper:]' '[:lower:]')"
      if [ "$bn_low" = "index.md" ] || [ "$bn_low" = "log.md" ]; then
        if [ "$f" != "$CM_ROOT/index.md" ]; then
          _hfm="$(mc_extract_meta "$f" | awk -F'\t' '$1 == "has_fm" { print $2; exit }')"
          if [ "$_hfm" = "1" ]; then
            _add_error "NESTED_INDEX_FRONTMATTER" "$(_rel_disp "$f")" "Nested $(basename -- "$f") must not contain YAML frontmatter (OKF v0.3 §8.1)"
          fi
        fi
        continue
      fi
      if [ "$bn_low" = "memory.md" ] || [ "$bn_low" = "migration.md" ] || [ "$bn_low" = "readme.md" ]; then
        continue
      fi

      printf '%s\n' "$f" >> "$DIR_MOD_PATHS"
      rel_from_dir="${f#"$DIR_ROOT"/}"
      if [ ! -f "$CDR_MD" ] || ! grep -Fq "$rel_from_dir" "$CDR_MD" 2>/dev/null; then
        _add_error "MISSING_CDR_ENTRY" "$(_rel_disp "$f")" "Module '$rel_from_dir' is missing from CDR.md"
      fi

      cdr_ref="$(mc_extract_meta "$f" | awk -F'\t' '$1 == "fm:cdr_ref" { cr=$2 } $1 == "fm:id" { id=$2 } END { print (cr != "" ? cr : id) }')"
      if [ -n "$cdr_ref" ]; then
        other="$(awk -F'\t' -v id="$cdr_ref" '$1 == id { print $2; exit }' "$SEEN_IDS_FILE")"
        if [ -n "$other" ]; then
          _add_error "DUPLICATE_CDR_ID" "$(_rel_disp "$f")" "Duplicate CDR identifier '$cdr_ref' (also in $other)"
        else
          printf '%s\t%s\n' "$cdr_ref" "$rel_from_dir" >> "$SEEN_IDS_FILE"
        fi
      fi
    done < <(find "$CM_ROOT" -type f -name '*.md' 2>/dev/null | awk -v cm="$CM_ROOT" '
      {
        rel = $0; if (substr(rel, 1, length(cm)+1) == cm "/") rel = substr(rel, length(cm)+2)
        n = split(rel, p, "/"); for (i=1;i<=n;i++) if (substr(p[i],1,1)==".") next
        print $0
      }' | LC_ALL=C sort)

    _check_secrets_and_injection_files "$DIR_MOD_PATHS"
  fi

  _check_workflows_in "$DIR_ROOT" "$KNOWN_SKILLS_FILE"
fi

_emit_report "$BUNDLE_ROOT" "$DIR_ROOT" "$FAMILY"
if [ -s "$ERRORS_TSV" ]; then
  exit 1
fi
exit 0
