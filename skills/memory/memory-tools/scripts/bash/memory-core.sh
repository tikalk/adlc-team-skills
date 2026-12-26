#!/usr/bin/env bash
# memory-core.sh — Pure Bash + POSIX awk OKF v0.3 core library for ADLC memory-tools.
# Zero Python dependencies; zero skills -> adlc-cli coupling.
#
# Can be sourced by sibling scripts in this skill OR invoked directly as a CLI:
#   memory-core.sh resolve-root <cwd>
#   memory-core.sh parse-frontmatter <file|->
#   memory-core.sh trust-tier <file|->
#   memory-core.sh resolve-path <ref> <source_file> <bundle_root> [okf_version]
#   memory-core.sh load-subsystems <bundle_root>

# Guard against double-sourcing
if [ "${_MC_CORE_LOADED:-0}" != "1" ]; then
_MC_CORE_LOADED=1

# ---------------------------------------------------------------------------
# Path normalization & physical resolution (no GNU-only realpath flags)
# ---------------------------------------------------------------------------

mc_abs_dir() {
  local d="$1"
  if [ -d "$d" ]; then
    (cd -P "$d" 2>/dev/null && pwd -P)
  fi
}

mc_abs_path() {
  local p="$1"
  if [ -d "$p" ]; then
    mc_abs_dir "$p"
    return $?
  fi
  local dir base resolved_dir
  dir="$(dirname -- "$p")"
  base="$(basename -- "$p")"
  if [ -d "$dir" ]; then
    resolved_dir="$(mc_abs_dir "$dir")"
    if [ -n "$resolved_dir" ]; then
      if [ "$resolved_dir" = "/" ]; then
        printf '/%s\n' "$base"
      else
        printf '%s/%s\n' "$resolved_dir" "$base"
      fi
      return 0
    fi
  fi
  return 1
}

# ---------------------------------------------------------------------------
# Memory-root resolution (canonical -> transition -> legacy, bounded walk-up)
# ---------------------------------------------------------------------------

_mc_dir_has_marker() {
  local mem_dir="$1"
  local kind="$2"
  [ -d "$mem_dir" ] || return 1
  [ -f "$mem_dir/index.md" ] && return 0
  if [ "$kind" = "canonical" ] && [ -f "$mem_dir/subsystems.yml" ]; then
    return 0
  fi
  local fam
  for fam in adr pdr chdr cdr; do
    if [ -d "$mem_dir/$fam" ] || [ -f "$mem_dir/$fam.md" ] || [ -f "$mem_dir/$fam/$fam.md" ]; then
      return 0
    fi
  done
  return 1
}

_mc_find_memory_dir() {
  local root="$1"
  if _mc_dir_has_marker "$root/docs/memory" "canonical"; then
    printf '%s\t%s\n' "$root/docs/memory" "canonical"
    return 0
  fi
  if _mc_dir_has_marker "$root/docs/adlc/memory" "transition"; then
    printf '%s\t%s\n' "$root/docs/adlc/memory" "transition"
    return 0
  fi
  if _mc_dir_has_marker "$root/.adlc/memory" "legacy"; then
    printf '%s\t%s\n' "$root/.adlc/memory" "legacy"
    return 0
  fi
  return 1
}

_mc_is_workspace_root() {
  local d="$1"
  [ -f "$d/.gitmodules" ] || [ -f "$d/.adlc/workspace.yml" ]
}

_mc_workspace_root_above() {
  local cur="$1"
  local parent
  parent="$(dirname -- "$cur")"
  while [ "$parent" != "$cur" ]; do
    if _mc_is_workspace_root "$parent"; then
      return 0
    fi
    cur="$parent"
    parent="$(dirname -- "$cur")"
  done
  return 1
}

_mc_find_git_toplevel() {
  local start="$1"
  local top=""
  if command -v git >/dev/null 2>&1; then
    top="$(git -C "$start" rev-parse --show-toplevel 2>/dev/null || true)"
    if [ -n "$top" ] && [ -d "$top" ]; then
      mc_abs_dir "$top"
      return 0
    fi
  fi
  local cur="$start"
  while true; do
    if [ -e "$cur/.git" ]; then
      printf '%s\n' "$cur"
      return 0
    fi
    local parent
    parent="$(dirname -- "$cur")"
    if [ "$parent" = "$cur" ]; then
      return 1
    fi
    cur="$parent"
  done
}

mc_resolve_memory_root() {
  local cwd="${1:-.}"
  local cur
  cur="$(mc_abs_dir "$cwd")"
  if [ -z "$cur" ]; then
    printf '\tnone\n'
    return 0
  fi

  local toplevel=""
  toplevel="$(_mc_find_git_toplevel "$cur" || true)"

  local found=""
  while true; do
    if found="$(_mc_find_memory_dir "$cur")"; then
      printf '%s\n' "$found"
      return 0
    fi

    if _mc_is_workspace_root "$cur"; then
      printf '\tnone\n'
      return 0
    fi

    if [ -n "$toplevel" ] && [ "$cur" = "$toplevel" ] && ! _mc_workspace_root_above "$cur"; then
      printf '\tnone\n'
      return 0
    fi

    local parent
    parent="$(dirname -- "$cur")"
    if [ "$parent" = "$cur" ]; then
      printf '\tnone\n'
      return 0
    fi
    cur="$parent"
  done
}

# ---------------------------------------------------------------------------
# JSON string escaping helper
# ---------------------------------------------------------------------------

mc_json_escape() {
  awk 'BEGIN {
    s = ARGV[1]
    gsub(/\\/, "\\\\", s)
    gsub(/"/, "\\\"", s)
    gsub(/\t/, "\\t", s)
    gsub(/\r/, "\\r", s)
    gsub(/\n/, "\\n", s)
    printf "\"%s\"", s
    exit
  }' "$1"
}

# ---------------------------------------------------------------------------
# POSIX awk OKF v0.3 YAML frontmatter parser & trust-tier engine
# ---------------------------------------------------------------------------
# Modes:
#   MODE="json"      -> emits {"frontmatter": {...}, "body": "..."}
#   MODE="trust"     -> emits human-reviewed | machine-confirmed | unverified
#   MODE="meta"      -> emits key<TAB>value lines for index/doctor
#   MODE="subsystems"-> parses subsystems.yml and emits one subsystem per line
#   MODE="raw_fm"    -> emits verbatim frontmatter block (LF normalized) or empty

_mc_run_yaml_awk() {
  local mode="$1"
  local input_file="${2:--}"
  awk -v MODE="$mode" '
  # --- JSON string escape ---
  function jesc(s,    out) {
    out = s
    gsub(/\\/, "\\\\", out)
    gsub(/"/, "\\\"", out)
    gsub(/\t/, "\\t", out)
    gsub(/\r/, "\\r", out)
    gsub(/\n/, "\\n", out)
    return "\"" out "\""
  }

  # --- Trim leading/trailing spaces & tabs ---
  function ltrim(s) { sub(/^[ \t]+/, "", s); return s }
  function rtrim(s) { sub(/[ \t]+$/, "", s); return s }
  function trim(s)  { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }

  # --- Count leading spaces ---
  function indent_of(s,    i, n) {
    n = length(s)
    for (i = 1; i <= n; i++) {
      if (substr(s, i, 1) != " ") return i - 1
    }
    return n
  }

  # --- Strip unquoted trailing YAML comment ---
  function strip_comment(line,    i, n, ch, in_s, in_d, prev) {
    n = length(line)
    in_s = 0; in_d = 0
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
        if (i == 1 || prev == " " || prev == "\t") {
          return rtrim(substr(line, 1, i - 1))
        }
      }
    }
    return rtrim(line)
  }

  # --- Find mapping colon outside quotes and brackets ---
  function find_key_colon(s,    i, n, ch, in_s, in_d, db, dk, nxt) {
    n = length(s)
    in_s = 0; in_d = 0; db = 0; dk = 0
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

  # --- Split text on comma outside quotes/brackets into out[1..cnt] ---
  function split_top_level(s, out,    i, n, ch, in_s, in_d, db, dk, buf, cnt) {
    delete out
    n = length(s)
    in_s = 0; in_d = 0; db = 0; dk = 0; buf = ""; cnt = 0
    for (i = 1; i <= n; i++) {
      ch = substr(s, i, 1)
      if (ch == "\\" && in_d && i < n) {
        buf = buf ch substr(s, i + 1, 1)
        i++
        continue
      }
      if (ch == "\047" && !in_d) {
        if (in_s && i < n && substr(s, i + 1, 1) == "\047") {
          buf = buf "\047\047"
          i++
          continue
        }
        in_s = !in_s
        buf = buf ch
      } else if (ch == "\"" && !in_s) {
        in_d = !in_d
        buf = buf ch
      } else if (!in_s && !in_d) {
        if (ch == "{") { db++; buf = buf ch }
        else if (ch == "}") { if (db > 0) db--; buf = buf ch }
        else if (ch == "[") { dk++; buf = buf ch }
        else if (ch == "]") { if (dk > 0) dk--; buf = buf ch }
        else if (ch == "," && db == 0 && dk == 0) {
          cnt++
          out[cnt] = buf
          buf = ""
        } else {
          buf = buf ch
        }
      } else {
        buf = buf ch
      }
    }
    cnt++
    out[cnt] = buf
    return cnt
  }

  # --- Unescape double-quoted YAML string ---
  function unescape_dq(s,    i, n, ch, nxt, out) {
    n = length(s)
    out = ""
    for (i = 1; i <= n; i++) {
      ch = substr(s, i, 1)
      if (ch == "\\" && i < n) {
        nxt = substr(s, i + 1, 1)
        if (nxt == "\"") out = out "\""
        else if (nxt == "\\") out = out "\\"
        else if (nxt == "n") out = out "\n"
        else if (nxt == "r") out = out "\r"
        else if (nxt == "t") out = out "\t"
        else if (nxt == "/") out = out "/"
        else out = out "\\" nxt
        i++
      } else {
        out = out ch
      }
    }
    return out
  }

  # --- Unquote YAML scalar to plain string ---
  function unquote_scalar(raw,    v, n) {
    v = trim(raw)
    n = length(v)
    if (n >= 2 && substr(v, 1, 1) == "\"" && substr(v, n, 1) == "\"") {
      return unescape_dq(substr(v, 2, n - 2))
    }
    if (n >= 2 && substr(v, 1, 1) == "\047" && substr(v, n, 1) == "\047") {
      v = substr(v, 2, n - 2)
      gsub(/\047\047/, "\047", v)
      return v
    }
    if (v == "null" || v == "Null" || v == "NULL" || v == "~") {
      return ""
    }
    return v
  }

  # --- Convert YAML scalar/flow to JSON string (preserving quoted strings!) ---
  function scalar_to_json(raw,    v, n, inner, parts, cnt, i, e, ci, kr, vr, out, first) {
    v = trim(raw)
    if (v == "") return "null"
    n = length(v)
    if (n >= 2 && substr(v, 1, 1) == "\"" && substr(v, n, 1) == "\"") {
      return jesc(unescape_dq(substr(v, 2, n - 2)))
    }
    if (n >= 2 && substr(v, 1, 1) == "\047" && substr(v, n, 1) == "\047") {
      inner = substr(v, 2, n - 2)
      gsub(/\047\047/, "\047", inner)
      return jesc(inner)
    }
    if (substr(v, 1, 1) == "{" && substr(v, n, 1) == "}") {
      inner = trim(substr(v, 2, n - 2))
      if (inner == "") return "{}"
      cnt = split_top_level(inner, parts)
      out = "{"; first = 1
      for (i = 1; i <= cnt; i++) {
        e = trim(parts[i])
        if (e == "") continue
        ci = find_key_colon(e)
        if (ci == 0) ci = index(e, ":")
        if (ci == 0) continue
        kr = unquote_scalar(substr(e, 1, ci - 1))
        vr = trim(substr(e, ci + 1))
        if (!first) out = out ", "
        first = 0
        out = out jesc(kr) ": " scalar_to_json(vr)
      }
      return out "}"
    }
    if (substr(v, 1, 1) == "[" && substr(v, n, 1) == "]") {
      inner = trim(substr(v, 2, n - 2))
      if (inner == "") return "[]"
      cnt = split_top_level(inner, parts)
      out = "["; first = 1
      for (i = 1; i <= cnt; i++) {
        e = trim(parts[i])
        if (e == "") continue
        if (!first) out = out ", "
        first = 0
        out = out scalar_to_json(e)
      }
      return out "]"
    }
    if (v == "null" || v == "Null" || v == "NULL" || v == "~") return "null"
    if (v == "true" || v == "True" || v == "TRUE") return "true"
    if (v == "false" || v == "False" || v == "FALSE") return "false"
    if (v ~ /^-?[0-9]+$/) return v
    if (v ~ /^-?[0-9]+\.[0-9]+$/) return v
    return jesc(v)
  }

  # --- Parse flow map { k: v, ... } into map_out[key] = plain_val ---
  function parse_flow_map(raw, map_out,    v, n, inner, parts, cnt, i, e, ci, kr, vr) {
    delete map_out
    v = trim(raw)
    n = length(v)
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
      kr = unquote_scalar(substr(e, 1, ci - 1))
      vr = unquote_scalar(substr(e, ci + 1))
      map_out[kr] = vr
    }
    return 1
  }

  # --- Parse flow list [ a, b, ... ] into list_out[1..cnt] ---
  function parse_flow_list(raw, list_out,    v, n, inner, parts, cnt, i, e, out_cnt) {
    delete list_out
    v = trim(raw)
    n = length(v)
    if (n < 2 || substr(v, 1, 1) != "[" || substr(v, n, 1) != "]") return 0
    inner = trim(substr(v, 2, n - 2))
    if (inner == "") return 0
    cnt = split_top_level(inner, parts)
    out_cnt = 0
    for (i = 1; i <= cnt; i++) {
      e = trim(parts[i])
      if (e == "") continue
      out_cnt++
      list_out[out_cnt] = unquote_scalar(e)
    }
    return out_cnt
  }

  # --- Pure Gregorian ISO-8601 to UTC epoch seconds (returns -1 on invalid) ---
  function is_leap(y) {
    return (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0))
  }
  function days_in_month(y, m) {
    if (m == 1 || m == 3 || m == 5 || m == 7 || m == 8 || m == 10 || m == 12) return 31
    if (m == 4 || m == 6 || m == 9 || m == 11) return 30
    if (m == 2) return is_leap(y) ? 29 : 28
    return 0
  }
  function iso_to_epoch(raw,    s, y, m, d, hh, mm, ss, rest, tz_sign, tz_h, tz_m, tz_off, days, yr, mo) {
    s = trim(raw)
    if (s == "") return -1
    if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) return -1
    y = substr(s, 1, 4) + 0
    m = substr(s, 6, 2) + 0
    d = substr(s, 9, 2) + 0
    if (m < 1 || m > 12 || d < 1 || d > days_in_month(y, m)) return -1
    rest = substr(s, 11)
    hh = 0; mm = 0; ss = 0; tz_off = 0
    if (rest != "") {
      if (rest !~ /^[Tt ][0-9][0-9]:[0-9][0-9]/) return -1
      hh = substr(rest, 2, 2) + 0
      mm = substr(rest, 5, 2) + 0
      rest = substr(rest, 7)
      if (substr(rest, 1, 1) == ":") {
        if (rest !~ /^:[0-9][0-9]/) return -1
        ss = substr(rest, 2, 2) + 0
        rest = substr(rest, 4)
      }
      if (hh > 23 || mm > 59 || ss > 59) return -1
      # Optional fractional seconds
      if (substr(rest, 1, 1) == ".") {
        sub(/^\.[0-9]+/, "", rest)
      }
      if (rest == "" || rest == "Z" || rest == "z") {
        tz_off = 0
      } else if (rest ~ /^[+-][0-9][0-9]:[0-9][0-9]$/) {
        tz_sign = (substr(rest, 1, 1) == "+") ? 1 : -1
        tz_h = substr(rest, 2, 2) + 0
        tz_m = substr(rest, 5, 2) + 0
        if (tz_h > 23 || tz_m > 59) return -1
        tz_off = tz_sign * (tz_h * 3600 + tz_m * 60)
      } else if (rest ~ /^[+-][0-9][0-9][0-9][0-9]$/) {
        tz_sign = (substr(rest, 1, 1) == "+") ? 1 : -1
        tz_h = substr(rest, 2, 2) + 0
        tz_m = substr(rest, 4, 2) + 0
        if (tz_h > 23 || tz_m > 59) return -1
        tz_off = tz_sign * (tz_h * 3600 + tz_m * 60)
      } else {
        return -1
      }
    }
    # Days since 1970-01-01
    days = 0
    if (y >= 1970) {
      for (yr = 1970; yr < y; yr++) days += is_leap(yr) ? 366 : 365
    } else {
      for (yr = y; yr < 1970; yr++) days -= is_leap(yr) ? 366 : 365
    }
    for (mo = 1; mo < m; mo++) days += days_in_month(y, mo)
    days += (d - 1)
    return days * 86400 + hh * 3600 + mm * 60 + ss - tz_off
  }

  # --- Recursive YAML node parser for JSON output ---
  function skip_blank(idx) {
    while (idx <= YN) {
      if (trim(strip_comment(YL[idx])) != "") return idx
      idx++
    }
    return YN + 1
  }

  function parse_node(idx, min_ind,    ci, st) {
    idx = skip_blank(idx)
    if (idx > YN) { NEXT_IDX = idx; return "null" }
    ci = indent_of(YL[idx])
    if (ci < min_ind) { NEXT_IDX = idx; return "null" }
    st = ltrim(strip_comment(YL[idx]))
    if (st == "-" || substr(st, 1, 2) == "- ") {
      return parse_list(idx, ci)
    }
    if (find_key_colon(st) > 0) {
      return parse_map(idx, ci)
    }
    NEXT_IDX = idx + 1
    return scalar_to_json(st)
  }

  function parse_list(idx, list_ind,    out, first, ci, rl, st, ad, cpos, item_ind, saved, val) {
    out = "["; first = 1
    while (1) {
      idx = skip_blank(idx)
      if (idx > YN) break
      ci = indent_of(YL[idx])
      if (ci != list_ind) break
      rl = strip_comment(YL[idx])
      st = substr(rl, ci + 1)
      if (st != "-" && substr(st, 1, 2) != "- ") break

      ad = ltrim(substr(st, 2))
      if (ad == "") {
        val = parse_node(idx + 1, list_ind + 1)
        idx = NEXT_IDX
      } else {
        cpos = find_key_colon(ad)
        if (cpos > 0 && substr(ad, 1, 1) != "{" && substr(ad, 1, 1) != "[") {
          item_ind = ci + length(st) - length(ad)
          saved = YL[idx]
          YL[idx] = sprintf("%" item_ind "s%s", "", ad)
          val = parse_map(idx, item_ind)
          YL[idx] = saved
          idx = NEXT_IDX
        } else {
          val = scalar_to_json(ad)
          idx++
        }
      }
      if (!first) out = out ", "
      first = 0
      out = out val
    }
    NEXT_IDX = idx
    return out "]"
  }

  function parse_map(idx, map_ind,    out, first, ci, rl, st, cpos, kr, vr, blk, bi, ln, l_ind, nidx, nind, nst, val) {
    out = "{"; first = 1
    while (1) {
      idx = skip_blank(idx)
      if (idx > YN) break
      ci = indent_of(YL[idx])
      if (ci != map_ind) break
      rl = strip_comment(YL[idx])
      st = substr(rl, ci + 1)
      if (st == "-" || substr(st, 1, 2) == "- ") break
      cpos = find_key_colon(st)
      if (cpos == 0) break

      kr = unquote_scalar(substr(st, 1, cpos - 1))
      vr = trim(substr(st, cpos + 1))

      if (vr == "|" || vr == ">" || vr == "|-" || vr == ">-") {
        blk = ""; idx++; bi = -1
        while (idx <= YN) {
          ln = YL[idx]
          if (trim(ln) == "") {
            blk = (blk == "" ? "" : blk "\n")
            idx++
            continue
          }
          l_ind = indent_of(ln)
          if (l_ind <= map_ind) break
          if (bi < 0) bi = l_ind
          if (vr ~ /^>/) {
            blk = (blk == "" ? trim(substr(ln, bi + 1)) : blk " " trim(substr(ln, bi + 1)))
          } else {
            blk = (blk == "" ? substr(ln, bi + 1) : blk "\n" substr(ln, bi + 1))
          }
          idx++
        }
        val = jesc(blk)
      } else if (vr != "") {
        val = scalar_to_json(vr)
        idx++
      } else {
        nidx = skip_blank(idx + 1)
        if (nidx <= YN) {
          nind = indent_of(YL[nidx])
          nst = ltrim(strip_comment(YL[nidx]))
          if (nind > map_ind) {
            val = parse_node(nidx, nind)
            idx = NEXT_IDX
          } else if (nind == map_ind && (nst == "-" || substr(nst, 1, 2) == "- ")) {
            val = parse_list(nidx, nind)
            idx = NEXT_IDX
          } else {
            val = "null"
            idx++
          }
        } else {
          val = "null"
          idx++
        }
      }
      if (!first) out = out ", "
      first = 0
      out = out jesc(kr) ": " val
    }
    NEXT_IDX = idx
    return out "}"
  }

  # --- Extract structured metadata & compute trust tier from YL[1..YN] ---
  function extract_meta(    idx, ci, rl, st, cpos, kr, vr, nidx, nind, nst, fmap, flist, fcnt, fi, blk, bi, ln, l_ind, v_ind, ad, sub_ind, s_rl, s_st, s_cpos, s_k, s_v) {
    GEN_AT_SET = 0; GEN_AT = ""
    VER_COUNT = 0
    REPOS_COUNT = 0
    PATHS_COUNT = 0
    TAGS_COUNT = 0
    idx = 1
    while (idx <= YN) {
      idx = skip_blank(idx)
      if (idx > YN) break
      ci = indent_of(YL[idx])
      if (ci != 0) { idx++; continue }
      rl = strip_comment(YL[idx])
      st = rl
      cpos = find_key_colon(st)
      if (cpos == 0) { idx++; continue }
      kr = unquote_scalar(substr(st, 1, cpos - 1))
      vr = trim(substr(st, cpos + 1))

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
          META["generated"] = unquote_scalar(vr)
          idx++
        } else {
          idx++
          while (idx <= YN) {
            idx = skip_blank(idx)
            if (idx > YN) break
            if (indent_of(YL[idx]) <= 0) break
            s_rl = strip_comment(YL[idx])
            s_st = ltrim(s_rl)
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
          # Flow list of maps or strings
          # Simple scan for { ... } inside [...]
          inner_v = trim(substr(vr, 2, length(vr) - 2))
          if (inner_v != "") {
            fcnt = split_top_level(inner_v, flist)
            for (fi = 1; fi <= fcnt; fi++) {
              if (substr(trim(flist[fi]), 1, 1) == "{") {
                parse_flow_map(flist[fi], fmap)
                VER_COUNT++
                VER_BY[VER_COUNT] = ("by" in fmap ? fmap["by"] : "")
                VER_AT[VER_COUNT] = ("at" in fmap ? fmap["at"] : "")
              } else if (trim(flist[fi]) != "") {
                VER_COUNT++
                VER_BY[VER_COUNT] = ""
                VER_AT[VER_COUNT] = unquote_scalar(flist[fi])
              }
            }
          }
          idx++
        } else if (vr != "") {
          VER_COUNT++
          VER_BY[VER_COUNT] = ""
          VER_AT[VER_COUNT] = unquote_scalar(vr)
          idx++
        } else {
          idx++
          while (idx <= YN) {
            idx = skip_blank(idx)
            if (idx > YN) break
            v_ind = indent_of(YL[idx])
            s_rl = strip_comment(YL[idx])
            s_st = substr(s_rl, v_ind + 1)
            if (v_ind == 0 && s_st != "-" && substr(s_st, 1, 2) != "- ") break
            if (s_st == "-" || substr(s_st, 1, 2) == "- ") {
              ad = ltrim(substr(s_st, 2))
              if (substr(ad, 1, 1) == "{") {
                parse_flow_map(ad, fmap)
                VER_COUNT++
                VER_BY[VER_COUNT] = ("by" in fmap ? fmap["by"] : "")
                VER_AT[VER_COUNT] = ("at" in fmap ? fmap["at"] : "")
                idx++
              } else if (find_key_colon(ad) > 0) {
                VER_COUNT++
                VER_BY[VER_COUNT] = ""; VER_AT[VER_COUNT] = ""
                s_cpos = find_key_colon(ad)
                s_k = unquote_scalar(substr(ad, 1, s_cpos - 1))
                s_v = unquote_scalar(substr(ad, s_cpos + 1))
                if (s_k == "by") VER_BY[VER_COUNT] = s_v
                if (s_k == "at") VER_AT[VER_COUNT] = s_v
                idx++
                while (idx <= YN) {
                  idx = skip_blank(idx)
                  if (idx > YN) break
                  sub_ind = indent_of(YL[idx])
                  if (sub_ind <= v_ind) break
                  s_rl = strip_comment(YL[idx])
                  s_st = substr(s_rl, sub_ind + 1)
                  if (s_st == "-" || substr(s_st, 1, 2) == "- ") break
                  s_cpos = find_key_colon(s_st)
                  if (s_cpos > 0) {
                    s_k = unquote_scalar(substr(s_st, 1, s_cpos - 1))
                    s_v = unquote_scalar(substr(s_st, s_cpos + 1))
                    if (s_k == "by") VER_BY[VER_COUNT] = s_v
                    if (s_k == "at") VER_AT[VER_COUNT] = s_v
                  }
                  idx++
                }
              } else if (ad != "") {
                VER_COUNT++
                VER_BY[VER_COUNT] = ""
                VER_AT[VER_COUNT] = unquote_scalar(ad)
                idx++
              } else {
                idx++
              }
            } else {
              idx++
            }
          }
        }
      } else if (kr == "repos" || kr == "paths" || kr == "tags") {
        if (vr != "") {
          if (substr(vr, 1, 1) == "[") {
            fcnt = parse_flow_list(vr, flist)
            for (fi = 1; fi <= fcnt; fi++) {
              if (kr == "repos") { REPOS_COUNT++; REPOS[REPOS_COUNT] = flist[fi] }
              else if (kr == "paths") { PATHS_COUNT++; PATHS[PATHS_COUNT] = flist[fi] }
              else { TAGS_COUNT++; TAGS[TAGS_COUNT] = flist[fi] }
            }
          } else {
            s_v = unquote_scalar(vr)
            if (s_v != "") {
              if (kr == "repos") { REPOS_COUNT++; REPOS[REPOS_COUNT] = s_v }
              else if (kr == "paths") { PATHS_COUNT++; PATHS[PATHS_COUNT] = s_v }
              else { TAGS_COUNT++; TAGS[TAGS_COUNT] = s_v }
            }
          }
          idx++
        } else {
          idx++
          while (idx <= YN) {
            idx = skip_blank(idx)
            if (idx > YN) break
            v_ind = indent_of(YL[idx])
            s_rl = strip_comment(YL[idx])
            s_st = substr(s_rl, v_ind + 1)
            if (v_ind == 0 && s_st != "-" && substr(s_st, 1, 2) != "- ") break
            if (substr(s_st, 1, 2) == "- ") {
              s_v = unquote_scalar(ltrim(substr(s_st, 2)))
              if (s_v != "") {
                if (kr == "repos") { REPOS_COUNT++; REPOS[REPOS_COUNT] = s_v }
                else if (kr == "paths") { PATHS_COUNT++; PATHS[PATHS_COUNT] = s_v }
                else { TAGS_COUNT++; TAGS[TAGS_COUNT] = s_v }
              }
            }
            idx++
          }
        }
      } else if (vr != "") {
        META[kr] = unquote_scalar(vr)
        idx++
      } else {
        idx++
      }
    }
  }

  function compute_trust(    gen_ep, i, by, at, v_ep, has_h, has_p) {
    gen_ep = -2
    if (GEN_AT_SET) {
      gen_ep = iso_to_epoch(GEN_AT)
      if (gen_ep == -1) return "unverified"
    }
    has_h = 0; has_p = 0
    for (i = 1; i <= VER_COUNT; i++) {
      by = trim(VER_BY[i])
      if (by == "") continue
      if (gen_ep != -2) {
        v_ep = iso_to_epoch(VER_AT[i])
        if (v_ep == -1 || v_ep < gen_ep) continue
      }
      if (substr(by, 1, 6) == "human:" && length(by) > 6) has_h = 1
      else if (substr(by, 1, 8) == "process:" && length(by) > 8) has_p = 1
    }
    if (has_h) return "human-reviewed"
    if (has_p) return "machine-confirmed"
    return "unverified"
  }

  function latest_verified_date(    i, v_ep, best_ep, best_raw) {
    best_ep = -1; best_raw = ""
    for (i = 1; i <= VER_COUNT; i++) {
      v_ep = iso_to_epoch(VER_AT[i])
      if (v_ep != -1 && v_ep > best_ep) {
        best_ep = v_ep
        best_raw = VER_AT[i]
      }
    }
    if (best_raw ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) {
      return substr(best_raw, 1, 10)
    }
    return ""
  }

  {
    line = $0
    sub(/\r$/, "", line)
    if (NR == 1) {
      sub(/^\xef\xbb\xbf/, "", line)
    }
    LINES[NR] = line
    TOTAL = NR
  }

  END {
    if (MODE == "subsystems") {
      # Parse subsystems.yml directly
      YN = TOTAL
      for (i = 1; i <= TOTAL; i++) YL[i] = LINES[i]
      idx = skip_blank(1)
      if (idx > YN) exit 0
      # Check if top-level has "subsystems:" key
      in_sub = 0; sub_ind = -1; has_sub_key = 0
      for (i = 1; i <= YN; i++) {
        rl = strip_comment(YL[i])
        if (trim(rl) == "") continue
        ci = indent_of(YL[i])
        st = substr(rl, ci + 1)
        cpos = find_key_colon(st)
        if (ci == 0 && cpos > 0 && unquote_scalar(substr(st, 1, cpos - 1)) == "subsystems") {
          has_sub_key = 1
          vr = trim(substr(st, cpos + 1))
          if (substr(vr, 1, 1) == "[") {
            fcnt = parse_flow_list(vr, flist)
            for (fi = 1; fi <= fcnt; fi++) {
              if (flist[fi] != "" && !(flist[fi] in SEEN)) { SEEN[flist[fi]] = 1; print flist[fi] }
            }
            exit 0
          }
          in_sub = 1; sub_ind = ci
          continue
        }
        if (has_sub_key && in_sub) {
          if (ci == 0 && st != "-" && substr(st, 1, 2) != "- ") break
          if (st == "-" || substr(st, 1, 2) == "- ") {
            is_list = 1
            ad = ltrim(substr(st, 2))
            if (substr(ad, 1, 1) == "{") {
              parse_flow_map(ad, fmap)
              nm = ("name" in fmap ? fmap["name"] : ("slug" in fmap ? fmap["slug"] : ("id" in fmap ? fmap["id"] : "")))
              if (nm != "" && !(nm in SEEN)) { SEEN[nm] = 1; print nm }
            } else if (find_key_colon(ad) > 0) {
              # Block object list item: scan for name/slug/id
              sc = find_key_colon(ad)
              sk = unquote_scalar(substr(ad, 1, sc - 1))
              sv = unquote_scalar(substr(ad, sc + 1))
              if (sk == "name" || sk == "slug" || sk == "id") {
                if (sv != "" && !(sv in SEEN)) { SEEN[sv] = 1; print sv }
              }
            } else if (ad != "") {
              nm = unquote_scalar(ad)
              if (nm != "" && !(nm in SEEN)) { SEEN[nm] = 1; print nm }
            }
          } else if (cpos > 0) {
            sk = unquote_scalar(substr(st, 1, cpos - 1))
            sv = unquote_scalar(substr(st, cpos + 1))
            if (is_list) {
              if (sk == "name" || sk == "slug" || sk == "id") {
                if (sv != "" && !(sv in SEEN)) { SEEN[sv] = 1; print sv }
              }
            } else {
              # Mapping under subsystems: (first nested indent level)
              if (map_ind == "" || ci == map_ind) {
                map_ind = ci
                if (sk != "" && !(sk in SEEN)) { SEEN[sk] = 1; print sk }
              }
            }
          }
        }
      }
      if (!has_sub_key) {
        # Top-level list or top-level mapping
        for (i = 1; i <= YN; i++) {
          rl = strip_comment(YL[i])
          if (trim(rl) == "") continue
          ci = indent_of(YL[i])
          if (ci != 0) continue
          st = rl
          if (substr(st, 1, 2) == "- ") {
            ad = ltrim(substr(st, 2))
            nm = unquote_scalar(ad)
            if (nm != "" && !(nm in SEEN)) { SEEN[nm] = 1; print nm }
          } else {
            cpos = find_key_colon(st)
            if (cpos > 0) {
              nm = unquote_scalar(substr(st, 1, cpos - 1))
              if (nm != "" && !(nm in SEEN)) { SEEN[nm] = 1; print nm }
            }
          }
        }
      }
      exit 0
    }

    # Check frontmatter delimiters
    has_fm = 0; fm_end = 0
    if (TOTAL >= 2 && LINES[1] ~ /^---[ \t]*$/) {
      for (i = 2; i <= TOTAL; i++) {
        if (LINES[i] ~ /^(---|\.\.\.)[ \t]*$/) {
          has_fm = 1
          fm_end = i
          break
        }
      }
    }

    if (MODE == "raw_fm") {
      if (has_fm) {
        for (i = 1; i <= fm_end; i++) print LINES[i]
      }
      exit 0
    }

    YN = 0
    if (has_fm) {
      for (i = 2; i < fm_end; i++) {
        YN++
        YL[YN] = LINES[i]
      }
    }

    if (MODE == "json") {
      fm_json = "{}"
      if (has_fm && YN > 0) {
        parsed = parse_node(1, 0)
        if (substr(parsed, 1, 1) == "{") fm_json = parsed
      }
      body = ""
      start_b = has_fm ? (fm_end + 1) : 1
      for (i = start_b; i <= TOTAL; i++) {
        body = body LINES[i] "\n"
      }
      # If input was completely empty, body is empty
      if (TOTAL == 0) body = ""
      printf "{\"frontmatter\": %s, \"body\": %s}\n", fm_json, jesc(body)
      exit 0
    }

    if (has_fm && YN > 0) {
      extract_meta()
    }

    if (MODE == "trust") {
      print compute_trust()
      exit 0
    }

    if (MODE == "meta") {
      print "has_fm\t" has_fm
      print "trust_tier\t" compute_trust()
      if (GEN_AT_SET) print "generated_at\t" GEN_AT
      lvd = latest_verified_date()
      if (lvd != "") print "latest_verified_date\t" lvd
      # First H1 heading in body
      start_b = has_fm ? (fm_end + 1) : 1
      for (i = start_b; i <= TOTAL; i++) {
        if (LINES[i] ~ /^#[ \t]+/) {
          h = LINES[i]
          sub(/^#[ \t]+/, "", h)
          h = rtrim(h)
          print "first_h1\t" h
          break
        }
      }
      for (k in META) {
        v = META[k]
        gsub(/\t/, " ", v)
        gsub(/\n/, " ", v)
        print "fm:" k "\t" v
      }
      for (i = 1; i <= REPOS_COUNT; i++) print "repo\t" REPOS[i]
      for (i = 1; i <= PATHS_COUNT; i++) print "path\t" PATHS[i]
      for (i = 1; i <= TAGS_COUNT; i++) print "tag\t" TAGS[i]
      exit 0
    }
  }
  ' "$input_file"
}

mc_parse_frontmatter_json() {
  _mc_run_yaml_awk "json" "${1:--}"
}

mc_compute_trust_tier() {
  _mc_run_yaml_awk "trust" "${1:--}"
}

mc_extract_meta() {
  _mc_run_yaml_awk "meta" "${1:--}"
}

mc_extract_raw_frontmatter() {
  _mc_run_yaml_awk "raw_fm" "${1:--}"
}

mc_load_subsystems() {
  local bundle_root="$1"
  local sub_file="$bundle_root/subsystems.yml"
  [ -f "$sub_file" ] || return 0
  _mc_run_yaml_awk "subsystems" "$sub_file"
}

# ---------------------------------------------------------------------------
# OKF v0.3 §6.2 + §12.1 Path resolution
# ---------------------------------------------------------------------------

_mc_within_bundle() {
  local candidate="$1"
  local bundle_res="$2"
  [ "$candidate" = "$bundle_res" ] && return 0
  case "$candidate" in
    "$bundle_res"/*) return 0 ;;
    *) return 1 ;;
  esac
}

_mc_check_bundle_file() {
  local raw_path="$1"
  local bundle_res="$2"
  [ -f "$raw_path" ] || return 1
  local resolved
  resolved="$(mc_abs_path "$raw_path")" || return 1
  if _mc_within_bundle "$resolved" "$bundle_res" && [ -f "$resolved" ]; then
    printf '%s\n' "$resolved"
    return 0
  fi
  return 1
}

mc_resolve_okf_path() {
  local ref="$1"
  local source_file="$2"
  local bundle_root="$3"
  local okf_version="${4:-}"

  # Trim leading/trailing whitespace
  ref="${ref#"${ref%%[![:space:]]*}"}"
  ref="${ref%"${ref##*[![:space:]]}"}"

  [ -n "$ref" ] || return 1
  case "$ref" in
    \#*|http://*|https://*|mailto:*|ftp://*|tel:*) return 1 ;;
  esac

  local bundle_res
  bundle_res="$(mc_abs_dir "$bundle_root")" || return 1

  # Wikilink [[target]] or [[target|alias]] or [[target#heading]]
  case "$ref" in
    "[["*"]]")
      local inner="${ref#\[\[}"
      inner="${inner%\]\]}"
      inner="${inner%%|*}"
      inner="${inner%%#*}"
      inner="${inner#"${inner%%[![:space:]]*}"}"
      inner="${inner%"${inner##*[![:space:]]}"}"
      while [ "${inner#/}" != "$inner" ]; do inner="${inner#/}"; done
      [ -n "$inner" ] || return 1

      if _mc_check_bundle_file "$bundle_res/$inner" "$bundle_res"; then
        return 0
      fi
      case "$inner" in
        *.md) ;;
        *)
          if _mc_check_bundle_file "$bundle_res/$inner.md" "$bundle_res"; then
            return 0
          fi
          ;;
      esac
      return 1
      ;;
  esac

  # Standard markdown/path reference
  local clean="${ref%%#*}"
  clean="${clean%%\?*}"
  clean="${clean#"${clean%%[![:space:]]*}"}"
  clean="${clean%"${clean##*[![:space:]]}"}"
  [ -n "$clean" ] || return 1

  case "$clean" in
    /*)
      local stripped="$clean"
      while [ "${stripped#/}" != "$stripped" ]; do stripped="${stripped#/}"; done
      _mc_check_bundle_file "$bundle_res/$stripped" "$bundle_res"
      return $?
      ;;
  esac

  # Bare relative: resolve from source_file's parent first
  local src_parent
  src_parent="$(mc_abs_dir "$(dirname -- "$source_file")")"
  if [ -n "$src_parent" ]; then
    if _mc_check_bundle_file "$src_parent/$clean" "$bundle_res"; then
      return 0
    fi
  fi

  # OKF v0.3 §12.1 compatibility fallback for 0.2 / 0.1 / unversioned bundles
  case "$okf_version" in
    ""|"0.2"|"0.1"|"None"|"null")
      if _mc_check_bundle_file "$bundle_res/$clean" "$bundle_res"; then
        return 0
      fi
      ;;
  esac

  return 1
}

# ---------------------------------------------------------------------------
# Stale-after parser & atomic file write
# ---------------------------------------------------------------------------

mc_parse_stale_after_days() {
  local raw="${1:-}"
  awk -v s="$raw" 'BEGIN {
    gsub(/^[ \t]+|[ \t]+$/, "", s)
    s = tolower(s)
    if (s ~ /^[0-9]+[ \t]*[dwmy]?$/) {
      num = s; sub(/[ \t]*[dwmy]?$/, "", num)
      unit = s; sub(/^[0-9]+[ \t]*/, "", unit)
      if (unit == "" || unit == "d") mult = 1
      else if (unit == "w") mult = 7
      else if (unit == "m") mult = 30
      else if (unit == "y") mult = 365
      else exit 1
      print (num + 0) * mult
      exit 0
    }
    exit 1
  }'
}

# ---------------------------------------------------------------------------
# Layer 5 policy extraction: x-adlc-policy clauses -> TSV + skip notes
# ---------------------------------------------------------------------------
# Emits one TSV line per mechanical clause:
#   id<TAB>match(key=val|...)<TAB>action<TAB>reason<TAB>record
# Judgment-heavy clauses (no match map, or prose `when:`) are appended to the
# notes file and never compiled. Sorting/emission happen in the caller.

mc_extract_policy_clauses() {
  local src="$1"
  local tsv_out="$2"
  local notes_out="$3"
  local rec_label="${4:-unknown}"
  awk -v TSV_OUT="$tsv_out" -v NOTES_OUT="$notes_out" -v REC_LABEL="$rec_label" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function unquote(s) {
      s = trim(s)
      if (substr(s,1,1) == "\"" || substr(s,1,1) == "\x27") {
        q = substr(s,1,1)
        if (substr(s,length(s),1) == q) s = substr(s, 2, length(s)-2)
      }
      return s
    }
    function clean_id(s) { gsub(/[^A-Za-z0-9._-]/, "-", s); return s }
    function parse_flow_match(fm) {
      # Parse { k: v, ... } into known match fields appended to match_map.
      # mawk-safe: no 3-arg match(), no gensub.
      fm = trim(fm)
      sub(/^\{[ \t]*/, "", fm)
      sub(/[ \t]*\}$/, "", fm)
      n = split(fm, parts, ",")
      for (pi = 1; pi <= n; pi++) {
        kv = trim(parts[pi])
        cpos = index(kv, ":")
        if (cpos == 0) continue
        k = unquote(substr(kv, 1, cpos - 1))
        v = unquote(substr(kv, cpos + 1))
        if (k == "path_glob" || k == "command_glob" || k == "tool" || k == "attended") {
          # \037 separator survives pipe characters inside values.
          match_map = match_map (match_map == "" ? "" : "\037") k "=" v
        }
      }
    }
    function flush_clause() {
      if (pending) {
        if (cur_id != "" && match_map != "") {
          printf "%s\t%s\t%s\t%s\t%s\t%s\n", cur_id, match_map, action, reason, rec_override, REC_LABEL >> TSV_OUT
        } else if (cur_id != "") {
          printf "%s\t%s\n", REC_LABEL, cur_id >> NOTES_OUT
        } else if (action != "") {
          # Unnamed judgment-heavy clause (e.g. bare `when:` prose).
          printf "%s\tunnamed-prose-clause\n", REC_LABEL >> NOTES_OUT
        }
      }
      pending = 0; cur_id = ""; match_map = ""; action = ""; reason = ""; rec_override = ""
    }
    BEGIN { in_fm = 0; in_pol = 0; pending = 0; in_match = 0 }
    { sub(/\r$/, ""); if (NR == 1) sub(/^\xef\xbb\xbf/, "") }
    NR == 1 && /^---[ \t]*$/ { in_fm = 1; next }
    in_fm && /^(---|\.\.\.)[ \t]*$/ { flush_clause(); exit }
    !in_fm { next }
    {
      line = $0
      ind = 0
      while (substr(line, ind+1, 1) == " ") ind++
      rest = trim(line)
      if (in_pol == 0) {
        if (ind == 0 && rest ~ /^x-adlc-policy[ \t]*:([ \t]*\[[ \t]*\])?[ \t]*$/) {
          in_pol = 1; pending = 0; in_match = 0
        }
        next
      }
      # Policy block active.
      if (ind == 0 && rest != "") { flush_clause(); in_pol = 0; next }
      if (rest == "") next
      if (in_match) {
        cpos = index(rest, ":")
        k = (cpos > 0) ? unquote(substr(rest, 1, cpos - 1)) : ""
        v = (cpos > 0) ? unquote(substr(rest, cpos + 1)) : ""
        if (k == "path_glob" || k == "command_glob" || k == "tool" || k == "attended") {
          match_map = match_map (match_map == "" ? "" : "\037") k "=" v
          next
        }
        if (rest ~ /^-( |$)/ || ind <= mind) { in_match = 0 }
        else next
      }
      if (rest ~ /^-( |$)/) {
        flush_clause()
        pending = 1
        item = trim(substr(rest, 2))
        if (index(item, "match:") == 1) {
          fv = trim(substr(item, 7))
          if (fv != "") parse_flow_match(fv)
          else { in_match = 1; mind = 999 }
        } else if (index(item, "id:") == 1) {
          cur_id = clean_id(unquote(substr(item, 4)))
        }
        next
      }
      if (!pending) next
      cpos = index(rest, ":")
      if (cpos == 0) next
      k = unquote(substr(rest, 1, cpos - 1))
      v = trim(substr(rest, cpos + 1))
      if (k == "id") cur_id = clean_id(unquote(v))
      else if (k == "action") action = unquote(v)
      else if (k == "reason") reason = unquote(v)
      else if (k == "record") rec_override = unquote(v)
      else if (k == "when") { } # prose clause: match_map stays empty -> skipped
      else if (k == "match") {
        if (v != "") parse_flow_match(v)
        else { in_match = 1; mind = ind + 2 }
      }
    }
    END { flush_clause() }
  ' "$src"
}

mc_atomic_write() {
  local target="$1"
  local content_file="$2"
  local parent
  parent="$(dirname -- "$target")"
  mkdir -p "$parent"
  local base
  base="$(basename -- "$target")"
  local tmp
  tmp="$(mktemp "$parent/.${base}.XXXXXX")"
  cp "$content_file" "$tmp"
  chmod 0644 "$tmp"
  mv -f "$tmp" "$target"
}

fi # _MC_CORE_LOADED

# ---------------------------------------------------------------------------
# Direct CLI dispatch (when executed rather than sourced)
# ---------------------------------------------------------------------------

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  _cmd="${1:-}"
  shift || true
  case "$_cmd" in
    resolve-root)
      mc_resolve_memory_root "${1:-.}"
      ;;
    parse-frontmatter)
      mc_parse_frontmatter_json "${1:--}"
      ;;
    trust-tier)
      mc_compute_trust_tier "${1:--}"
      ;;
    resolve-path)
      mc_resolve_okf_path "${1:-}" "${2:-}" "${3:-}" "${4:-}"
      ;;
    load-subsystems)
      mc_load_subsystems "${1:-.}"
      ;;
    *)
      echo "usage: memory-core.sh <resolve-root|parse-frontmatter|trust-tier|resolve-path|load-subsystems> [args...]" >&2
      exit 2
      ;;
  esac
fi
