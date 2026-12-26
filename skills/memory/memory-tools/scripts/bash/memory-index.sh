#!/usr/bin/env bash
# memory-index.sh — Pure Bash + POSIX awk deterministic OKF v0.3 Index Compiler.
# Zero Python dependencies; zero skills -> adlc-cli coupling.
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-core.sh
source "$_SCRIPT_DIR/memory-core.sh"

ROOT_ARG=""
DIRECTIVES_ARG=""
FAMILY="all"
CHECK_MODE=0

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
    --check)
      CHECK_MODE=1
      shift
      ;;
    -h|--help)
      echo "usage: memory-index.sh [--root <dir>] [--directives <dir>] [--family adr|pdr|chdr|cdr|org|all] [--check]"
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

NEED_BUNDLE=1
[ "$FAMILY" = "org" ] && NEED_BUNDLE=0

NEED_DIRECTIVES=0
if [ -n "$DIRECTIVES_ARG" ]; then
  case "$FAMILY" in
    all|org|cdr) NEED_DIRECTIVES=1 ;;
  esac
fi

if [ "$FAMILY" = "org" ] && [ -z "$DIRECTIVES_ARG" ]; then
  echo "error: --family org requires --directives <dir>" >&2
  exit 2
fi

BUNDLE_ROOT=""
if [ "$NEED_BUNDLE" -eq 1 ]; then
  if [ -n "$ROOT_ARG" ]; then
    if [ ! -d "$ROOT_ARG" ]; then
      echo "error: memory root does not exist: $ROOT_ARG" >&2
      exit 2
    fi
    BUNDLE_ROOT="$(mc_abs_dir "$ROOT_ARG")"
  else
    _rr="$(mc_resolve_memory_root "$PWD")"
    BUNDLE_ROOT="${_rr%%$'\t'*}"
    if [ -z "$BUNDLE_ROOT" ] && [ "$NEED_DIRECTIVES" -eq 0 ]; then
      echo "error: could not resolve memory root (pass --root <dir>)" >&2
      exit 2
    fi
  fi
fi

DIRECTIVES_ROOT=""
if [ "$NEED_DIRECTIVES" -eq 1 ]; then
  if [ ! -d "$DIRECTIVES_ARG" ]; then
    echo "error: directives root does not exist: $DIRECTIVES_ARG" >&2
    exit 2
  fi
  DIRECTIVES_ROOT="$(mc_abs_dir "$DIRECTIVES_ARG")"
fi

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/memory-index.XXXXXX")"
trap 'rm -rf "$TMP_WORK"' EXIT

PLANNED_LIST="$TMP_WORK/planned.tsv"
: > "$PLANNED_LIST"

_plan_file() {
  local target="$1"
  local content_file="$2"
  printf '%s\t%s\n' "$target" "$content_file" >> "$PLANNED_LIST"
}

# Batch-scan markdown files with one POSIX awk invocation.
# Emits TSV rows:
#   Bundle mode:     sort_pfx \t sort_hasnum \t sort_num \t record_id \t rel \t title \t status \t sub_system \t dir_sub \t use_when \t trust_tier \t superseded_by \t is_archived
#   Directives mode: sort_pfx \t sort_hasnum \t sort_num \t record_id \t rel \t doc_type \t title \t description \t gen_date \t ver_date \t status \t is_stale \t is_archived \t trust_tier \t use_when \t full_path
_batch_scan_records() {
  local scan_mode="$1"
  local base_dir="$2"
  local files_list="$3"
  local today_ymd
  today_ymd="$(date -u +%Y-%m-%d)"

  awk -v SCAN_MODE="$scan_mode" -v BASE_DIR="$base_dir" -v TODAY="$today_ymd" '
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
      if (ch == "\047" && !in_d) {
        if (in_s && i < n && substr(line, i + 1, 1) == "\047") { i++; continue }
        in_s = !in_s
      } else if (ch == "\"" && !in_s) {
        in_d = !in_d
      } else if (ch == "#" && !in_s && !in_d) {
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
      if (ch == "\047" && !in_d) {
        if (in_s && i < n && substr(s, i + 1, 1) == "\047") { i++; continue }
        in_s = !in_s
      } else if (ch == "\"" && !in_s) {
        in_d = !in_d
      } else if (!in_s && !in_d) {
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
    delete out; n = length(s); in_s = 0; in_d = 0; db = 0; dk = 0; buf = ""; cnt = 0
    for (i = 1; i <= n; i++) {
      ch = substr(s, i, 1)
      if (ch == "\\" && in_d && i < n) { buf = buf ch substr(s, i + 1, 1); i++; continue }
      if (ch == "\047" && !in_d) {
        if (in_s && i < n && substr(s, i + 1, 1) == "\047") { buf = buf "\047\047"; i++; continue }
        in_s = !in_s; buf = buf ch
      } else if (ch == "\"" && !in_s) { in_d = !in_d; buf = buf ch }
      else if (!in_s && !in_d) {
        if (ch == "{") { db++; buf = buf ch }
        else if (ch == "}") { if (db > 0) db--; buf = buf ch }
        else if (ch == "[") { dk++; buf = buf ch }
        else if (ch == "]") { if (dk > 0) dk--; buf = buf ch }
        else if (ch == "," && db == 0 && dk == 0) { cnt++; out[cnt] = buf; buf = "" }
        else buf = buf ch
      } else buf = buf ch
    }
    cnt++; out[cnt] = buf; return cnt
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
        else if (nxt == "r") out = out ""
        else if (nxt == "t") out = out " "
        else if (nxt == "/") out = out "/"
        else out = out "\\" nxt
        i++
      } else out = out ch
    }
    return out
  }
  function unquote_scalar(raw,    v, n) {
    v = trim(raw); n = length(v)
    if (n >= 2 && substr(v, 1, 1) == "\"" && substr(v, n, 1) == "\"") return unescape_dq(substr(v, 2, n - 2))
    if (n >= 2 && substr(v, 1, 1) == "\047" && substr(v, n, 1) == "\047") {
      v = substr(v, 2, n - 2); gsub(/\047\047/, "\047", v); return v
    }
    if (v == "null" || v == "Null" || v == "NULL" || v == "~") return ""
    return v
  }
  function parse_flow_map(raw, map_out,    v, n, inner, parts, cnt, i, e, ci, kr, vr) {
    delete map_out; v = trim(raw); n = length(v)
    if (n < 2 || substr(v, 1, 1) != "{" || substr(v, n, 1) != "}") return 0
    inner = trim(substr(v, 2, n - 2)); if (inner == "") return 1
    cnt = split_top_level(inner, parts)
    for (i = 1; i <= cnt; i++) {
      e = trim(parts[i]); if (e == "") continue
      ci = find_key_colon(e); if (ci == 0) ci = index(e, ":"); if (ci == 0) continue
      kr = unquote_scalar(substr(e, 1, ci - 1))
      vr = unquote_scalar(substr(e, ci + 1))
      map_out[kr] = vr
    }
    return 1
  }
  function is_leap(y) { return (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) }
  function days_in_month(y, m) {
    if (m == 1 || m == 3 || m == 5 || m == 7 || m == 8 || m == 10 || m == 12) return 31
    if (m == 4 || m == 6 || m == 9 || m == 11) return 30
    if (m == 2) return is_leap(y) ? 29 : 28
    return 0
  }
  function ymd_to_days(y, m, d,    days, yr, mo) {
    days = 0
    if (y >= 1970) { for (yr = 1970; yr < y; yr++) days += is_leap(yr) ? 366 : 365 }
    else { for (yr = y; yr < 1970; yr++) days -= is_leap(yr) ? 366 : 365 }
    for (mo = 1; mo < m; mo++) days += days_in_month(y, mo)
    return days + (d - 1)
  }
  function iso_to_epoch(raw,    s, y, m, d, hh, mm, ss, rest, tz_sign, tz_h, tz_m, tz_off, days) {
    s = trim(raw)
    if (s == "" || s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) return -1
    y = substr(s, 1, 4) + 0; m = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
    if (m < 1 || m > 12 || d < 1 || d > days_in_month(y, m)) return -1
    rest = substr(s, 11); hh = 0; mm = 0; ss = 0; tz_off = 0
    if (rest != "") {
      if (rest !~ /^[Tt ][0-9][0-9]:[0-9][0-9]/) return -1
      hh = substr(rest, 2, 2) + 0; mm = substr(rest, 5, 2) + 0; rest = substr(rest, 7)
      if (substr(rest, 1, 1) == ":") {
        if (rest !~ /^:[0-9][0-9]/) return -1
        ss = substr(rest, 2, 2) + 0; rest = substr(rest, 4)
      }
      if (hh > 23 || mm > 59 || ss > 59) return -1
      if (substr(rest, 1, 1) == ".") sub(/^\.[0-9]+/, "", rest)
      if (rest == "" || rest == "Z" || rest == "z") tz_off = 0
      else if (rest ~ /^[+-][0-9][0-9]:[0-9][0-9]$/) {
        tz_sign = (substr(rest, 1, 1) == "+") ? 1 : -1
        tz_h = substr(rest, 2, 2) + 0; tz_m = substr(rest, 5, 2) + 0
        if (tz_h > 23 || tz_m > 59) return -1
        tz_off = tz_sign * (tz_h * 3600 + tz_m * 60)
      } else return -1
    }
    days = ymd_to_days(y, m, d)
    return days * 86400 + hh * 3600 + mm * 60 + ss - tz_off
  }
  function stale_days_of(raw,    s, num, unit, mult) {
    s = tolower(trim(raw))
    if (s ~ /^[0-9]+[ \t]*[dwmy]?$/) {
      num = s; sub(/[ \t]*[dwmy]?$/, "", num)
      unit = s; sub(/^[0-9]+[ \t]*/, "", unit)
      if (unit == "" || unit == "d") mult = 1
      else if (unit == "w") mult = 7
      else if (unit == "m") mult = 30
      else if (unit == "y") mult = 365
      else return -1
      return (num + 0) * mult
    }
    return -1
  }
  function clean_tsv(s) {
    gsub(/\t/, " ", s)
    gsub(/\r|\n/, " ", s)
    return s
  }
  function is_archived_status(st,    l) {
    l = tolower(st)
    return (l == "deprecated" || l == "superseded" || l == "archived" || l == "rejected" || l == "obsolete" || l == "withdrawn" || l == "retired")
  }
  function process_file(fpath,    n, i, line, has_fm, fm_end, YN, YL, idx, ci, rl, st, cpos, kr, vr, blk, bi, ln, l_ind, s_rl, s_st, s_cpos, s_k, s_v, fmap, flist, fcnt, fi, inner_v, v_ind, ad, sub_ind, GEN_AT_SET, GEN_AT, VER_COUNT, VER_BY, VER_AT, META, gen_ep, v_ep, has_h, has_p, by, trust, best_ep, best_raw, ver_date, gen_date, stale_d, is_stale, v_days, first_h1, rel, fname, stem, dir_sub, rec_id, title, raw_status, sup_by, is_arch, fm_sub, sub_sys, use_when, doc_type, desc, spfx, shas, snum, rest_num) {
    if (fpath == "") return
    n = 0
    while ((getline line < fpath) > 0) {
      sub(/\r$/, "", line)
      if (n == 0) sub(/^\xef\xbb\xbf/, "", line)
      n++
      LINES[n] = line
    }
    close(fpath)

    has_fm = 0; fm_end = 0
    if (n >= 2 && LINES[1] ~ /^---[ \t]*$/) {
      for (i = 2; i <= n; i++) {
        if (LINES[i] ~ /^(---|\.\.\.)[ \t]*$/) { has_fm = 1; fm_end = i; break }
      }
    }
    YN = 0
    if (has_fm) {
      for (i = 2; i < fm_end; i++) { YN++; YL[YN] = LINES[i] }
    }

    delete META; delete VER_BY; delete VER_AT
    GEN_AT_SET = 0; GEN_AT = ""; VER_COUNT = 0

    idx = 1
    while (idx <= YN) {
      while (idx <= YN && trim(strip_comment(YL[idx])) == "") idx++
      if (idx > YN) break
      ci = indent_of(YL[idx])
      if (ci != 0) { idx++; continue }
      rl = strip_comment(YL[idx])
      cpos = find_key_colon(rl)
      if (cpos == 0) { idx++; continue }
      kr = unquote_scalar(substr(rl, 1, cpos - 1))
      vr = trim(substr(rl, cpos + 1))

      if (vr == "|" || vr == ">" || vr == "|-" || vr == ">-") {
        blk = ""; idx++; bi = -1
        while (idx <= YN) {
          ln = YL[idx]
          if (trim(ln) == "") { idx++; continue }
          l_ind = indent_of(ln)
          if (l_ind <= 0) break
          if (bi < 0) bi = l_ind
          blk = (blk == "" ? trim(substr(ln, bi + 1)) : blk " " trim(substr(ln, bi + 1)))
          idx++
        }
        META[kr] = blk
      } else if (kr == "generated") {
        if (vr != "" && substr(vr, 1, 1) == "{") {
          parse_flow_map(vr, fmap)
          if ("at" in fmap) { GEN_AT_SET = 1; GEN_AT = fmap["at"] }
          idx++
        } else if (vr != "") {
          META["generated"] = unquote_scalar(vr); idx++
        } else {
          idx++
          while (idx <= YN) {
            while (idx <= YN && trim(strip_comment(YL[idx])) == "") idx++
            if (idx > YN || indent_of(YL[idx]) <= 0) break
            s_st = ltrim(strip_comment(YL[idx]))
            s_cpos = find_key_colon(s_st)
            if (s_cpos > 0) {
              s_k = unquote_scalar(substr(s_st, 1, s_cpos - 1))
              s_v = unquote_scalar(substr(s_st, s_cpos + 1))
              if (s_k == "at") { GEN_AT_SET = 1; GEN_AT = s_v }
            }
            idx++
          }
        }
      } else if (kr == "verified") {
        if (vr != "" && substr(vr, 1, 1) == "[") {
          inner_v = trim(substr(vr, 2, length(vr) - 2))
          if (inner_v != "") {
            fcnt = split_top_level(inner_v, flist)
            for (fi = 1; fi <= fcnt; fi++) {
              if (substr(trim(flist[fi]), 1, 1) == "{") {
                parse_flow_map(flist[fi], fmap)
                VER_COUNT++; VER_BY[VER_COUNT] = ("by" in fmap ? fmap["by"] : ""); VER_AT[VER_COUNT] = ("at" in fmap ? fmap["at"] : "")
              } else if (trim(flist[fi]) != "") {
                VER_COUNT++; VER_BY[VER_COUNT] = ""; VER_AT[VER_COUNT] = unquote_scalar(flist[fi])
              }
            }
          }
          idx++
        } else if (vr != "") {
          VER_COUNT++; VER_BY[VER_COUNT] = ""; VER_AT[VER_COUNT] = unquote_scalar(vr); idx++
        } else {
          idx++
          while (idx <= YN) {
            while (idx <= YN && trim(strip_comment(YL[idx])) == "") idx++
            if (idx > YN) break
            v_ind = indent_of(YL[idx])
            s_rl = strip_comment(YL[idx])
            s_st = substr(s_rl, v_ind + 1)
            if (v_ind == 0 && s_st != "-" && substr(s_st, 1, 2) != "- ") break
            if (s_st == "-" || substr(s_st, 1, 2) == "- ") {
              ad = ltrim(substr(s_st, 2))
              if (substr(ad, 1, 1) == "{") {
                parse_flow_map(ad, fmap)
                VER_COUNT++; VER_BY[VER_COUNT] = ("by" in fmap ? fmap["by"] : ""); VER_AT[VER_COUNT] = ("at" in fmap ? fmap["at"] : "")
                idx++
              } else if (find_key_colon(ad) > 0) {
                VER_COUNT++; VER_BY[VER_COUNT] = ""; VER_AT[VER_COUNT] = ""
                s_cpos = find_key_colon(ad)
                s_k = unquote_scalar(substr(ad, 1, s_cpos - 1)); s_v = unquote_scalar(substr(ad, s_cpos + 1))
                if (s_k == "by") VER_BY[VER_COUNT] = s_v
                if (s_k == "at") VER_AT[VER_COUNT] = s_v
                idx++
                while (idx <= YN) {
                  while (idx <= YN && trim(strip_comment(YL[idx])) == "") idx++
                  if (idx > YN) break
                  sub_ind = indent_of(YL[idx])
                  if (sub_ind <= v_ind) break
                  s_rl = strip_comment(YL[idx]); s_st = substr(s_rl, sub_ind + 1)
                  if (s_st == "-" || substr(s_st, 1, 2) == "- ") break
                  s_cpos = find_key_colon(s_st)
                  if (s_cpos > 0) {
                    s_k = unquote_scalar(substr(s_st, 1, s_cpos - 1)); s_v = unquote_scalar(substr(s_st, s_cpos + 1))
                    if (s_k == "by") VER_BY[VER_COUNT] = s_v
                    if (s_k == "at") VER_AT[VER_COUNT] = s_v
                  }
                  idx++
                }
              } else if (ad != "") {
                VER_COUNT++; VER_BY[VER_COUNT] = ""; VER_AT[VER_COUNT] = unquote_scalar(ad); idx++
              } else idx++
            } else idx++
          }
        }
      } else if (vr != "") {
        META[kr] = unquote_scalar(vr); idx++
      } else idx++
    }

    # Trust tier
    gen_ep = -2
    if (GEN_AT_SET) {
      gen_ep = iso_to_epoch(GEN_AT)
    }
    has_h = 0; has_p = 0
    if (gen_ep != -1) {
      for (i = 1; i <= VER_COUNT; i++) {
        by = trim(VER_BY[i]); if (by == "") continue
        if (gen_ep != -2) {
          v_ep = iso_to_epoch(VER_AT[i])
          if (v_ep == -1 || v_ep < gen_ep) continue
        }
        if (substr(by, 1, 6) == "human:" && length(by) > 6) has_h = 1
        else if (substr(by, 1, 8) == "process:" && length(by) > 8) has_p = 1
      }
    }
    trust = has_h ? "human-reviewed" : (has_p ? "machine-confirmed" : "unverified")

    # First H1
    first_h1 = ""
    for (i = (has_fm ? fm_end + 1 : 1); i <= n; i++) {
      if (LINES[i] ~ /^#[ \t]+/) {
        first_h1 = LINES[i]; sub(/^#[ \t]+/, "", first_h1); first_h1 = rtrim(first_h1); break
      }
    }

    rel = fpath
    if (substr(rel, 1, length(BASE_DIR) + 1) == BASE_DIR "/") rel = substr(rel, length(BASE_DIR) + 2)
    fname = rel; sub(/^.*\//, "", fname)
    stem = fname; sub(/\.md$/, "", stem)

    if (SCAN_MODE == "bundle") {
      dir_sub = (index(rel, "/") > 0) ? substr(rel, 1, index(rel, "/") - 1) : ""
      rec_id = ("id" in META && META["id"] != "") ? META["id"] : (("cdr_ref" in META && META["cdr_ref"] != "") ? META["cdr_ref"] : stem)
      rec_id = trim(rec_id)
      title = ("title" in META && META["title"] != "") ? META["title"] : (first_h1 != "" ? first_h1 : rec_id)
      title = trim(title)
      raw_status = ("status" in META && META["status"] != "") ? trim(META["status"]) : "active"
      sup_by = ("superseded_by" in META && META["superseded_by"] != "") ? trim(META["superseded_by"]) : ""
      is_arch = (is_archived_status(raw_status) || sup_by != "") ? 1 : 0
      fm_sub = ("x-adlc-sub-system" in META && META["x-adlc-sub-system"] != "") ? META["x-adlc-sub-system"] : (("sub_system" in META && META["sub_system"] != "") ? META["sub_system"] : (("subsystem" in META && META["subsystem"] != "") ? META["subsystem"] : ""))
      sub_sys = (trim(fm_sub) != "") ? trim(fm_sub) : (dir_sub != "" ? dir_sub : "general")
      use_when = ("x-adlc-use-when" in META && META["x-adlc-use-when"] != "") ? META["x-adlc-use-when"] : (("use_when" in META && META["use_when"] != "") ? META["use_when"] : (("description" in META && META["description"] != "") ? META["description"] : title))
      use_when = trim(use_when)

      if (match(rec_id, /^[A-Za-z-]+?[0-9]+$/) && match(rec_id, /[0-9]+$/)) {
        spfx = tolower(substr(rec_id, 1, RSTART - 1))
        shas = 1
        snum = sprintf("%020d", substr(rec_id, RSTART, RLENGTH) + 0)
      } else {
        spfx = tolower(rec_id); shas = 0; snum = "00000000000000000000"
      }
      printf "%s\t%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%d\n", \
        clean_tsv(spfx), shas, snum, clean_tsv(rec_id), clean_tsv(rel), clean_tsv(title), \
        clean_tsv(raw_status), clean_tsv(sub_sys), clean_tsv(dir_sub), clean_tsv(use_when), \
        trust, clean_tsv(sup_by), is_arch
    } else {
      rec_id = ("cdr_ref" in META && META["cdr_ref"] != "") ? META["cdr_ref"] : (("id" in META && META["id"] != "") ? META["id"] : stem)
      rec_id = trim(rec_id)
      doc_type = ("type" in META && META["type"] != "") ? trim(META["type"]) : "Rule"
      title = ("title" in META && META["title"] != "") ? trim(META["title"]) : (first_h1 != "" ? first_h1 : stem)
      desc = ("description" in META && META["description"] != "") ? trim(META["description"]) : title
      use_when = ("x-adlc-use-when" in META && META["x-adlc-use-when"] != "") ? trim(META["x-adlc-use-when"]) : (("use_when" in META && META["use_when"] != "") ? trim(META["use_when"]) : "")
      gen_raw = GEN_AT_SET ? GEN_AT : (("generated" in META) ? META["generated"] : "")
      gen_date = (gen_raw ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) ? substr(gen_raw, 1, 10) : "—"

      best_ep = -1; best_raw = ""
      for (i = 1; i <= VER_COUNT; i++) {
        v_ep = iso_to_epoch(VER_AT[i])
        if (v_ep != -1 && v_ep > best_ep) { best_ep = v_ep; best_raw = VER_AT[i] }
      }
      ver_date = (best_raw ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) ? substr(best_raw, 1, 10) : "—"
      raw_status = ("status" in META && META["status"] != "") ? trim(META["status"]) : "stable"
      sup_by = ("superseded_by" in META && META["superseded_by"] != "") ? trim(META["superseded_by"]) : ""
      is_arch = (is_archived_status(raw_status) || sup_by != "") ? 1 : 0

      is_stale = 0
      if (!is_arch && ("stale_after" in META)) {
        stale_d = stale_days_of(META["stale_after"])
        if (stale_d >= 0 && ver_date != "—") {
          v_days = ymd_to_days(substr(ver_date,1,4)+0, substr(ver_date,6,2)+0, substr(ver_date,9,2)+0)
          if ((TODAY_DAYS - v_days) > stale_d) is_stale = 1
        }
      }

      if (match(rec_id, /^[A-Za-z-]+?[0-9]+$/) && match(rec_id, /[0-9]+$/)) {
        spfx = tolower(substr(rec_id, 1, RSTART - 1))
        shas = 1
        snum = sprintf("%020d", substr(rec_id, RSTART, RLENGTH) + 0)
      } else {
        spfx = tolower(rec_id); shas = 0; snum = "00000000000000000000"
      }
      printf "%s\t%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%d\t%d\t%s\t%s\t%s\n", \
        clean_tsv(spfx), shas, snum, clean_tsv(rec_id), clean_tsv(rel), clean_tsv(doc_type), \
        clean_tsv(title), clean_tsv(desc), gen_date, ver_date, clean_tsv(raw_status), \
        is_stale, is_arch, trust, clean_tsv(use_when), clean_tsv(fpath)
    }
  }
  BEGIN {
    TODAY_DAYS = ymd_to_days(substr(TODAY,1,4)+0, substr(TODAY,6,2)+0, substr(TODAY,9,2)+0)
  }
  { process_file($0) }
  ' "$files_list" | LC_ALL=C sort -t $'\t' -k1,1 -k2,2n -k3,3 -k4,4 -k5,5
}

_family_title() {
  case "$1" in
    adr)  echo "Architecture Decision Records (ADR)" ;;
    pdr)  echo "Product Decision Records (PDR)" ;;
    chdr) echo "Change Decision Records (ChDR)" ;;
    cdr)  echo "Context Directive Records (CDR)" ;;
    *)    printf '%s\n' "$1" | tr '[:lower:]' '[:upper:]' ;;
  esac
}

_order_subsystems() {
  local canon_file="$1"
  local disc_file="$2"
  awk -v CANON="$canon_file" '
    BEGIN {
      while ((getline line < CANON) > 0) {
        if (line != "" && !(line in canon_idx)) { canon_idx[line] = ++cn }
      }
      close(CANON)
    }
    $0 != "" && !($0 in seen) {
      seen[$0] = 1
      if ($0 in canon_idx) printf "0\t%08d\t%s\t%s\n", canon_idx[$0], tolower($0), $0
      else printf "1\t00000000\t%s\t%s\n", tolower($0), $0
    }
  ' "$disc_file" | LC_ALL=C sort -t $'\t' -k1,1n -k2,2n -k3,3 -k4,4 | cut -f4
}

# ---------------------------------------------------------------------------
# Bundle compilation
# ---------------------------------------------------------------------------

if [ -n "$BUNDLE_ROOT" ]; then
  CANON_FILE="$TMP_WORK/canonical_subsystems.txt"
  mc_load_subsystems "$BUNDLE_ROOT" > "$CANON_FILE"

  PRESENT_FAMILIES=()
  for fam in adr pdr chdr cdr; do
    if [ -d "$BUNDLE_ROOT/$fam" ]; then
      PRESENT_FAMILIES+=("$fam")
      fam_dir="$BUNDLE_ROOT/$fam"
      flist="$TMP_WORK/files_${fam}.txt"
      find "$fam_dir" -type f -name '*.md' 2>/dev/null | awk -v fam="$fam" -v fdir="$fam_dir" '
        {
          rel = $0
          if (substr(rel, 1, length(fdir) + 1) == fdir "/") rel = substr(rel, length(fdir) + 2)
          # skip hidden path segments
          n = split(rel, parts, "/")
          for (i = 1; i <= n; i++) if (substr(parts[i], 1, 1) == ".") next
          bn = tolower(parts[n])
          if (bn == "index.md" || bn == "log.md" || bn == "memory.md" || bn == fam ".md") next
          print $0
        }
      ' | LC_ALL=C sort > "$flist"

      _batch_scan_records "bundle" "$fam_dir" "$flist" > "$TMP_WORK/recs_${fam}.tsv"

      # Immediate non-hidden subdirectories
      find "$fam_dir" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | awk '
        {
          n = $0; sub(/^.*\//, "", n)
          if (substr(n, 1, 1) != ".") print n
        }
      ' | awk '{ printf "%s\t%s\n", tolower($0), $0 }' | LC_ALL=C sort -t $'\t' -k1,1 -k2,2 | cut -f2 > "$TMP_WORK/dirs_${fam}.txt"
    fi
  done

  # 1. Render <bundle>/index.md
  ROOT_IDX_OUT="$TMP_WORK/root_index.md"
  ROOT_TITLE="Memory Index"
  RAW_FM_FILE="$TMP_WORK/root_raw_fm.txt"
  : > "$RAW_FM_FILE"
  if [ -f "$BUNDLE_ROOT/index.md" ]; then
    mc_extract_raw_frontmatter "$BUNDLE_ROOT/index.md" > "$RAW_FM_FILE"
    _t="$(mc_extract_meta "$BUNDLE_ROOT/index.md" | awk -F'\t' '$1 == "fm:title" { print $2; exit }')"
    [ -n "$_t" ] && ROOT_TITLE="$_t"
  fi
  if [ ! -s "$RAW_FM_FILE" ]; then
    cat > "$RAW_FM_FILE" <<EOF
---
okf_version: "0.3"
title: "$ROOT_TITLE"
description: "OKF v0.3 memory bundle index"
---
EOF
  fi

  {
    cat "$RAW_FM_FILE"
    printf '\n# %s\n\n## Families\n\n' "$ROOT_TITLE"
    if [ "${#PRESENT_FAMILIES[@]}" -eq 0 ]; then
      printf '_No memory families present._\n'
    else
      for fam in "${PRESENT_FAMILIES[@]}"; do
        recs_tsv="$TMP_WORK/recs_${fam}.tsv"
        dirs_txt="$TMP_WORK/dirs_${fam}.txt"
        act="$(awk -F'\t' 'BEGIN{c=0} $13==0{c++} END{print c+0}' "$recs_tsv")"
        arc="$(awk -F'\t' 'BEGIN{c=0} $13==1{c++} END{print c+0}' "$recs_tsv")"
        ftitle="$(_family_title "$fam")"
        printf '* [%s](%s/%s.md) — %d active, %d archived\n' "$ftitle" "$fam" "$fam" "$act" "$arc"
        while IFS= read -r sub; do
          [ -n "$sub" ] || continue
          sact="$(awk -F'\t' -v s="$sub" 'BEGIN{c=0} $9==s && $13==0{c++} END{print c+0}' "$recs_tsv")"
          printf '  * [%s](%s/%s/index.md) (%d active)\n' "$sub" "$fam" "$sub" "$sact"
        done < <(_order_subsystems "$CANON_FILE" "$dirs_txt")
      done
    fi
  } > "$ROOT_IDX_OUT"
  _plan_file "$BUNDLE_ROOT/index.md" "$ROOT_IDX_OUT"

  # 2. Render <bundle>/MEMORY.md
  MEM_OUT="$TMP_WORK/MEMORY.md"
  MEM_PREFIX="$TMP_WORK/mem_prefix.txt"
  if [ -f "$BUNDLE_ROOT/MEMORY.md" ]; then
    awk '
      BEGIN { in_fence = 0; found = 0; n = 0 }
      {
        line = $0; sub(/\r$/, "", line)
        s = line; sub(/^[ \t]+/, "", s)
        if (substr(s, 1, 3) == "```" || substr(s, 1, 3) == "~~~") {
          in_fence = !in_fence
        } else if (!in_fence && line ~ /^##[ \t]+Index[ \t]*$/) {
          found = 1; exit
        }
        n++; L[n] = line
      }
      END {
        while (n > 0 && L[n] == "") n--
        has_nonws = 0
        for (i = 1; i <= n; i++) if (L[i] ~ /[^ \t]/) { has_nonws = 1; break }
        if (!has_nonws) { print "# Memory" }
        else { for (i = 1; i <= n; i++) print L[i] }
      }
    ' "$BUNDLE_ROOT/MEMORY.md" > "$MEM_PREFIX"
  else
    printf '# Memory\n' > "$MEM_PREFIX"
  fi

  {
    cat "$MEM_PREFIX"
    printf '\n## Index\n\n'
    if [ "${#PRESENT_FAMILIES[@]}" -eq 0 ]; then
      printf '_No indexed families._\n'
    else
      for fam in "${PRESENT_FAMILIES[@]}"; do
        recs_tsv="$TMP_WORK/recs_${fam}.tsv"
        dirs_txt="$TMP_WORK/dirs_${fam}.txt"
        act="$(awk -F'\t' 'BEGIN{c=0} $13==0{c++} END{print c+0}' "$recs_tsv")"
        arc="$(awk -F'\t' 'BEGIN{c=0} $13==1{c++} END{print c+0}' "$recs_tsv")"
        fam_up="$(printf '%s' "$fam" | tr '[:lower:]' '[:upper:]')"
        printf -- '- [%s](%s/%s.md): %d active, %d archived\n' "$fam_up" "$fam" "$fam" "$act" "$arc"
        while IFS= read -r sub; do
          [ -n "$sub" ] || continue
          sact="$(awk -F'\t' -v s="$sub" 'BEGIN{c=0} $9==s && $13==0{c++} END{print c+0}' "$recs_tsv")"
          printf '  - [%s](%s/%s/index.md) (%d active)\n' "$sub" "$fam" "$sub" "$sact"
        done < <(_order_subsystems "$CANON_FILE" "$dirs_txt")
      done
    fi
  } > "$MEM_OUT"
  _plan_file "$BUNDLE_ROOT/MEMORY.md" "$MEM_OUT"

  # 3. Render <family>/<family>.md and <family>/<sub-system>/index.md
  for fam in "${PRESENT_FAMILIES[@]}"; do
    if [ "$FAMILY" != "all" ] && [ "$FAMILY" != "$fam" ]; then
      continue
    fi
    recs_tsv="$TMP_WORK/recs_${fam}.tsv"
    dirs_txt="$TMP_WORK/dirs_${fam}.txt"
    disc_subs="$TMP_WORK/disc_subs_${fam}.txt"
    {
      cat "$dirs_txt"
      awk -F'\t' '{ print $8 }' "$recs_tsv"
    } > "$disc_subs"
    ord_subs="$TMP_WORK/ord_subs_${fam}.txt"
    _order_subsystems "$CANON_FILE" "$disc_subs" > "$ord_subs"

    fam_out="$TMP_WORK/fam_${fam}.md"
    ftitle="$(_family_title "$fam")"

    awk -F'\t' -v FTITLE="$ftitle" -v DIRS_FILE="$dirs_txt" -v SUBS_FILE="$ord_subs" '
      function esc(s) {
        gsub(/[ \t\r\n]+/, " ", s)
        sub(/^ +/, "", s); sub(/ +$/, "", s)
        gsub(/\|/, "\\|", s)
        return s
      }
      BEGIN {
        while ((getline d < DIRS_FILE) > 0) if (d != "") is_dir[d] = 1
        close(DIRS_FILE)
        nsubs = 0
        while ((getline s < SUBS_FILE) > 0) if (s != "") { nsubs++; subs[nsubs] = s }
        close(SUBS_FILE)
        nact = 0; narc = 0
      }
      {
        rid = $4; rel = $5; title = $6; status = $7; sub_s = $8; use_w = $10; trust = $11; sup = $12; arch = $13 + 0
        if (arch == 0) {
          nact++
          a_id[nact] = rid; a_rel[nact] = rel; a_sub[nact] = sub_s; a_title[nact] = title
          a_status[nact] = status; a_trust[nact] = trust; a_uw[nact] = use_w
          sub_act[sub_s]++
        } else {
          narc++
          r_id[narc] = rid; r_rel[narc] = rel; r_sub[narc] = sub_s; r_title[narc] = title
          r_status[narc] = status; r_sup[narc] = sup
          sub_arc[sub_s]++
        }
      }
      END {
        print "# " FTITLE
        print ""
        print "## Sub-System Topic Map"
        print ""
        if (nsubs == 0) {
          print "_No sub-systems._"
        } else {
          print "| Sub-System | Active | Archived | Index |"
          print "|------------|--------|----------|-------|"
          for (i = 1; i <= nsubs; i++) {
            s = subs[i]
            il = (s in is_dir) ? ("[" s "/index.md](" s "/index.md)") : "—"
            printf "| %s | %d | %d | %s |\n", esc(s), sub_act[s] + 0, sub_arc[s] + 0, il
          }
        }
        print ""
        print "## Active"
        print ""
        if (nact == 0) {
          print "_No active records._"
        } else {
          print "| ID | Sub-System | Title | Status | Trust | Use When |"
          print "|----|------------|-------|--------|-------|----------|"
          for (i = 1; i <= nact; i++) {
            printf "| [%s](%s) | %s | %s | %s | %s | %s |\n", \
              esc(a_id[i]), a_rel[i], esc(a_sub[i]), esc(a_title[i]), esc(a_status[i]), esc(a_trust[i]), esc(a_uw[i])
          }
        }
        print ""
        print "## Archived / Deprecated"
        print ""
        if (narc == 0) {
          print "_None._"
        } else {
          print "| ID | Sub-System | Title | Status | Superseded By |"
          print "|----|------------|-------|--------|---------------|"
          for (i = 1; i <= narc; i++) {
            sup_c = (r_sup[i] != "") ? esc(r_sup[i]) : "—"
            printf "| [%s](%s) | %s | %s | %s | %s |\n", \
              esc(r_id[i]), r_rel[i], esc(r_sub[i]), esc(r_title[i]), esc(r_status[i]), sup_c
          }
        }
      }
    ' "$recs_tsv" > "$fam_out"
    _plan_file "$BUNDLE_ROOT/$fam/$fam.md" "$fam_out"

    # Sub-system index.md files (NO frontmatter)
    fam_up="$(printf '%s' "$fam" | tr '[:lower:]' '[:upper:]')"
    sub_idx_n=0
    while IFS= read -r sub; do
      [ -n "$sub" ] || continue
      sub_idx_n=$((sub_idx_n + 1))
      sub_out="$TMP_WORK/sub_${fam}_${sub_idx_n}.md"
      awk -F'\t' -v FAM_UP="$fam_up" -v SUB="$sub" '
        BEGIN { print "# " FAM_UP " — " SUB; print ""; c = 0 }
        $9 == SUB && $13 == 0 {
          c++
          rel = $5
          sub("^" SUB "/", "", rel)
          rid = $4; title = $6; uw = $10
          if (uw != "" && tolower(uw) != tolower(title)) {
            printf "* [%s](%s) — %s: %s\n", rid, rel, title, uw
          } else {
            printf "* [%s](%s) — %s\n", rid, rel, title
          }
        }
        END { if (c == 0) print "_No active records._" }
      ' "$recs_tsv" > "$sub_out"
      _plan_file "$BUNDLE_ROOT/$fam/$sub/index.md" "$sub_out"
    done < "$dirs_txt"
  done
fi

# ---------------------------------------------------------------------------
# Directives compilation (--directives <dir>)
# ---------------------------------------------------------------------------

_humanize_dir_name() {
  awk -v s="$1" 'BEGIN {
    n = split(s, parts, /[-_]+/)
    out = ""
    for (i = 1; i <= n; i++) {
      if (parts[i] == "") continue
      w = toupper(substr(parts[i], 1, 1)) tolower(substr(parts[i], 2))
      out = (out == "" ? w : out " " w)
    }
    print out
  }'
}

if [ -n "$DIRECTIVES_ROOT" ] && [ -d "$DIRECTIVES_ROOT/context_modules" ]; then
  CM_ROOT="$DIRECTIVES_ROOT/context_modules"
  D_FLIST="$TMP_WORK/dir_files.txt"
  find "$CM_ROOT" -type f -name '*.md' 2>/dev/null | awk -v cm="$CM_ROOT" '
    {
      rel = $0
      if (substr(rel, 1, length(cm) + 1) == cm "/") rel = substr(rel, length(cm) + 2)
      n = split(rel, parts, "/")
      for (i = 1; i <= n; i++) if (substr(parts[i], 1, 1) == ".") next
      bn = tolower(parts[n])
      if (bn == "index.md" || bn == "log.md" || bn == "memory.md") next
      print $0
    }
  ' | LC_ALL=C sort > "$D_FLIST"

  D_RECS="$TMP_WORK/dir_recs.tsv"
  _batch_scan_records "directives" "$DIRECTIVES_ROOT" "$D_FLIST" > "$D_RECS"

  # 1. Render <directives>/CDR.md
  CDR_OUT="$TMP_WORK/CDR.md"
  awk -F'\t' '
    function esc(s) {
      gsub(/[ \t\r\n]+/, " ", s)
      sub(/^ +/, "", s); sub(/ +$/, "", s)
      gsub(/\|/, "\\|", s)
      return s
    }
    BEGIN { nact = 0; narc = 0 }
    {
      rid = $4; rel = $5; dtype = $6; title = $7; desc = $8; gdate = $9; vdate = $10
      status = $11; stale = $12 + 0; arch = $13 + 0; trust = $14; uw = $15
      if (arch == 0) {
        nact++
        a_id[nact] = rid; a_rel[nact] = rel; a_type[nact] = dtype; a_desc[nact] = desc
        a_gd[nact] = gdate; a_vd[nact] = vdate
        a_st[nact] = stale ? (status " `stale`") : status
        a_tr[nact] = trust; a_uw[nact] = uw
      } else {
        narc++
        r_id[narc] = rid; r_rel[narc] = rel; r_type[narc] = dtype; r_desc[narc] = desc; r_st[narc] = status
      }
    }
    END {
      print "# Context Directive Records (Derived Index)"
      print ""
      print "> Auto-generated by `memory-index`. Do not edit manually."
      print "> Source of truth: `context_modules/` module frontmatter."
      print ""
      print "## CDR Index"
      print ""
      if (nact == 0) {
        print "_No active directives._"
      } else {
        print "| ID | Path | Type | Description | Generated | Verified | Status | Trust | Use When |"
        print "|----|------|------|-------------|-----------|----------|--------|-------|----------|"
        for (i = 1; i <= nact; i++) {
          printf "| %s | %s | %s | %s | %s | %s | %s | %s | %s |\n", \
            esc(a_id[i]), esc(a_rel[i]), esc(a_type[i]), esc(a_desc[i]), \
            esc(a_gd[i]), esc(a_vd[i]), esc(a_st[i]), esc(a_tr[i]), esc(a_uw[i])
        }
      }
      if (narc > 0) {
        print ""
        print "## Archived / Deprecated"
        print ""
        print "| ID | Path | Type | Description | Status |"
        print "|----|------|------|-------------|--------|"
        for (i = 1; i <= narc; i++) {
          printf "| %s | %s | %s | %s | %s |\n", \
            esc(r_id[i]), esc(r_rel[i]), esc(r_type[i]), esc(r_desc[i]), esc(r_st[i])
        }
      }
    }
  ' "$D_RECS" > "$CDR_OUT"
  _plan_file "$DIRECTIVES_ROOT/CDR.md" "$CDR_OUT"

  # 2. Render context_modules/**/index.md
  CM_DIRS="$TMP_WORK/cm_dirs.txt"
  {
    printf '%s\n' "$CM_ROOT"
    find "$CM_ROOT" -mindepth 1 -type d 2>/dev/null | awk -v cm="$CM_ROOT" '
      {
        rel = $0
        if (substr(rel, 1, length(cm) + 1) == cm "/") rel = substr(rel, length(cm) + 2)
        n = split(rel, parts, "/")
        for (i = 1; i <= n; i++) if (substr(parts[i], 1, 1) == ".") next
        print $0
      }
    ' | LC_ALL=C sort
  } > "$CM_DIRS"

  cm_idx_n=0
  while IFS= read -r cur_dir; do
    [ -n "$cur_dir" ] || continue
    cm_idx_n=$((cm_idx_n + 1))
    cm_out="$TMP_WORK/cm_idx_${cm_idx_n}.md"
    prefix_fm_file="$TMP_WORK/cm_fm_${cm_idx_n}.txt"
    : > "$prefix_fm_file"

    if [ "$cur_dir" = "$CM_ROOT" ]; then
      heading="Context Modules"
      if [ -f "$cur_dir/index.md" ]; then
        _ov="$(mc_extract_meta "$cur_dir/index.md" | awk -F'\t' '$1 == "fm:okf_version" { print $2; exit }')"
        _ht="$(mc_extract_meta "$cur_dir/index.md" | awk -F'\t' '$1 == "fm:title" { print $2; exit }')"
        if [ -n "$_ov" ]; then
          mc_extract_raw_frontmatter "$cur_dir/index.md" > "$prefix_fm_file"
        fi
        [ -n "$_ht" ] && heading="$_ht"
      fi
    else
      heading="$(_humanize_dir_name "$(basename -- "$cur_dir")")"
    fi

    child_dirs_file="$TMP_WORK/cm_cdirs_${cm_idx_n}.txt"
    find "$cur_dir" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | awk '
      { n = $0; sub(/^.*\//, "", n); if (substr(n, 1, 1) != ".") printf "%s\t%s\n", tolower(n), n }
    ' | LC_ALL=C sort -t $'\t' -k1,1 -k2,2 | cut -f2 > "$child_dirs_file"

    dir_recs_file="$TMP_WORK/cm_drecs_${cm_idx_n}.tsv"
    awk -F'\t' -v CDIR="$cur_dir" '
      $13 == 0 {
        fp = $16
        parent = fp; sub(/\/[^\/]+$/, "", parent)
        if (parent == CDIR) {
          fn = fp; sub(/^.*\//, "", fn)
          printf "%s\t%s\t%s\t%s\t%s\n", tolower($7), fn, $7, $8, $15
        }
      }
    ' "$D_RECS" | LC_ALL=C sort -t $'\t' -k1,1 -k2,2 > "$dir_recs_file"

    {
      if [ -s "$prefix_fm_file" ]; then
        cat "$prefix_fm_file"
        printf '\n'
      fi
      printf '# %s\n\n' "$heading"
      has_items=0
      while IFS= read -r cdir; do
        [ -n "$cdir" ] || continue
        has_items=1
        printf '* [%s](%s/index.md)\n' "$(_humanize_dir_name "$cdir")" "$cdir"
      done < "$child_dirs_file"
      while IFS=$'\t' read -r _lt fn title desc uw; do
        [ -n "$fn" ] || continue
        has_items=1
        summary="${desc:-$uw}"
        if [ -n "$summary" ] && [ "$(printf '%s' "$summary" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$title" | tr '[:upper:]' '[:lower:]')" ]; then
          printf '* [%s](%s) - %s\n' "$title" "$fn" "$summary"
        else
          printf '* [%s](%s)\n' "$title" "$fn"
        fi
      done < "$dir_recs_file"
      if [ "$has_items" -eq 0 ]; then
        printf '_No active modules._\n'
      fi
    } > "$cm_out"
    _plan_file "$cur_dir/index.md" "$cm_out"
  done < "$CM_DIRS"
fi

# ---------------------------------------------------------------------------
# Layer 5 policy compilation: x-adlc-policy clauses -> policies/memory-guard.yml
# (Contract 3: compiled only — never hand-edited; deterministic output.)
# ---------------------------------------------------------------------------

if [ "$FAMILY" = "all" ] && [ -n "$BUNDLE_ROOT" ]; then
  POLICY_TMP="$TMP_WORK/policy_clauses.tsv"
  : > "$POLICY_TMP"
  POLICY_NOTES="$TMP_WORK/policy_notes.txt"
  : > "$POLICY_NOTES"

  for fam in adr pdr chdr cdr; do
    recs_tsv="$TMP_WORK/recs_${fam}.tsv"
    [ -s "$recs_tsv" ] || continue
    # Scan each ACTIVE record file for x-adlc-policy ($13 = is_archived flag).
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      src="$BUNDLE_ROOT/$fam/$rel"
      [ -f "$src" ] || continue
      mc_extract_policy_clauses "$src" "$POLICY_TMP" "$POLICY_NOTES" "$fam/$(basename -- "$src")"
    done < <(awk -F'\t' '$13 == 0 { print $5 }' "$recs_tsv")
  done

  POLICY_OUT="$TMP_WORK/memory-guard.yml"
  : > "$POLICY_OUT"
  printf '# Compiled policy bundle — do not hand-edit (source of truth: x-adlc-policy frontmatter).\n' >> "$POLICY_OUT"
  printf '# Compiled by memory-index. mode lives in .hooks.json, never here (Contract 3).\n' >> "$POLICY_OUT"
  while IFS= read -r note; do
    [ -n "$note" ] || continue
    printf '# skipped (judgment-heavy, not mechanical): %s\n' "$note" >> "$POLICY_OUT"
  done < "$POLICY_NOTES"
  printf 'version: 1\n' >> "$POLICY_OUT"
  if [ -s "$POLICY_TMP" ]; then
    printf 'clauses:\n' >> "$POLICY_OUT"
    # Deterministic: clauses sorted by id. Field 5 = explicit record override,
    # field 6 = default source attribution (written when field 5 empty).
    # Emission happens in awk so empty fields are never collapsed by IFS.
    LC_ALL=C sort -t $'\t' -k1,1 "$POLICY_TMP" | awk -F'\t' -v OUT="$POLICY_OUT" '
      function jqesc(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return s }
      function emit(cid, cmap, cact, creason, crec) {
        print "  - id: " cid >> OUT
        print "    match:" >> OUT
        n = split(cmap, fields, "\037")
        for (i = 1; i <= n; i++) {
          eq = index(fields[i], "=")
          mk = substr(fields[i], 1, eq - 1)
          mv = substr(fields[i], eq + 1)
          if (mk == "attended") print "      " mk ": " mv >> OUT
          else printf "      %s: \"%s\"\n", mk, jqesc(mv) >> OUT
        }
        print "    action: " cact >> OUT
        if (creason != "") printf "    reason: \"%s\"\n", jqesc(creason) >> OUT
        if (crec != "") print "    record: " crec >> OUT
      }
      {
        crec = $5
        if (crec == "") crec = $6
        emit($1, $2, $3, $4, crec)
      }
    '
  else
    printf 'clauses: []\n' >> "$POLICY_OUT"
  fi
  _plan_file "$BUNDLE_ROOT/policies/memory-guard.yml" "$POLICY_OUT"
fi

# ---------------------------------------------------------------------------
# Apply or --check planned outputs in deterministic sorted order
# ---------------------------------------------------------------------------

STALE_COUNT=0
while IFS=$'\t' read -r target_path content_file; do
  [ -n "$target_path" ] || continue
  if [ -f "$target_path" ] && cmp -s "$content_file" "$target_path"; then
    # Up to date; ensure 0644 if mode was 0600 (when not in --check mode)
    if [ "$CHECK_MODE" -eq 0 ]; then
      _perm="$(stat -c '%a' "$target_path" 2>/dev/null || stat -f '%Lp' "$target_path" 2>/dev/null || true)"
      if [ "$_perm" = "600" ]; then
        chmod 0644 "$target_path"
      fi
    fi
  else
    STALE_COUNT=$((STALE_COUNT + 1))
    if [ "$CHECK_MODE" -eq 1 ]; then
      printf 'stale: %s\n' "$target_path" >&2
    else
      mc_atomic_write "$target_path" "$content_file"
    fi
  fi
done < <(LC_ALL=C sort -t $'\t' -k1,1 "$PLANNED_LIST")

if [ "$CHECK_MODE" -eq 1 ] && [ "$STALE_COUNT" -gt 0 ]; then
  exit 1
fi
exit 0
