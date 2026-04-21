#!/usr/bin/env bash
# xhs-favorites.sh — export Xiaohongshu favorites via playwright-cli + local Chrome CDP.
#
# Lives under xhs-export/ but operates from the repo root (where pyproject.toml
# and all module dirs sit). Invoke from the repo:
#   cd /root/workspace/PlanB
#   ./xhs-export/xhs-favorites.sh harvest
#
# Usage:
#   ./xhs-export/xhs-favorites.sh harvest [OUT_JSONL]
#   ./xhs-export/xhs-favorites.sh enrich  [LIMIT] [IN_JSONL] [OUT_JSONL]
#
# Prereqs: local Chrome running with --remote-debugging-port=9222 (tunneled to
# the server as http://localhost:9222), and logged in to xiaohongshu.com.

set -euo pipefail

# Script lives at <repo>/xhs-export/xhs-favorites.sh — cd up one level so all
# internal paths are repo-root-relative and `uv run` finds pyproject.toml.
cd "$(dirname "$(realpath "$0")")/.."

MODULE_DIR="xhs-export"
PY_DIR="${MODULE_DIR}/py"

CDP_URL="${CDP_URL:-http://localhost:9222}"
PY=( uv run --quiet python )  # run python via uv so the project venv is used

die() { echo "error: $*" >&2; exit 1; }

attach_browser() {
  curl -fsS "${CDP_URL}/json/version" >/dev/null \
    || die "Chrome DevTools not reachable at ${CDP_URL}. Check the SSH reverse tunnel."
  playwright-cli attach --cdp="${CDP_URL}" >/dev/null
}

get_user_id() {
  playwright-cli --raw eval '
    () => window.__INITIAL_STATE__?.user?.userInfo?._rawValue?.user_id
       || window.__INITIAL_STATE__?.user?.userInfo?._rawValue?.userId
       || null
  ' | tr -d '"' | tr -d '\n'
}

jitter() { awk 'BEGIN{srand(); printf "%.2f\n", 1.2 + rand()*1.2}'; }

# ----- harvest ------------------------------------------------------------
# Navigate to the favorites tab, scroll until the Vue store reports
# hasMore=false, then dump the accumulated `user.notes[activeTab]` array.

cmd_harvest() {
  local out="${1:-${MODULE_DIR}/favorites-list.jsonl}"
  attach_browser
  local uid
  uid="$(get_user_id)"
  [[ -n "$uid" && "$uid" != "null" ]] \
    || die "could not detect user_id — make sure a xiaohongshu.com tab is open and logged in"
  echo "[+] user_id=${uid}"

  playwright-cli goto "https://www.xiaohongshu.com/user/profile/${uid}?tab=fav" >/dev/null
  sleep 3

  local read_state_js='
    () => {
      const unwrap = (v) => {
        if (v === null || typeof v !== "object") return v;
        if ("_rawValue" in v && "__v_isRef" in v) return unwrap(v._rawValue);
        return v;
      };
      const u = window.__INITIAL_STATE__?.user || {};
      const idx = (unwrap(u.activeTab) || {}).index;
      const notes = unwrap(u.notes) || [];
      const queries = unwrap(u.noteQueries) || [];
      const arr = notes[idx] || [];
      const q = queries[idx] || {};
      return {n: arr.length, more: !!q.hasMore, idx};
    }
  '

  local prev=-1 stable=0
  for i in $(seq 1 500); do
    playwright-cli --raw eval '
      () => {
        window.scrollTo(0, document.body.scrollHeight);
        for (const s of [".feeds-container", ".note-scroll-list", "[class*=scroll]"]) {
          for (const el of document.querySelectorAll(s)) el.scrollTop = el.scrollHeight;
        }
      }
    ' >/dev/null
    sleep "$(jitter)"

    read -r cur more idx < <(playwright-cli --raw eval "$read_state_js" \
      | "${PY[@]}" "${PY_DIR}/state_progress.py")

    if (( i % 10 == 0 )); then
      echo "  [${i}] notes=${cur}  hasMore=${more}"
    fi

    if [[ "$more" == "0" ]]; then
      echo "[+] hasMore=false — reached end at ${cur} notes"
      break
    fi

    if [[ "$cur" == "$prev" ]]; then
      stable=$((stable + 1))
      (( stable >= 6 )) && { echo "[+] no growth for 6 ticks — stopping at ${cur} notes"; break; }
    else
      stable=0
    fi
    prev="$cur"
  done

  # Dump the accumulated notes (Vue-unwrapped) to JSONL via dump_list.py.
  playwright-cli --raw eval '
    () => {
      const unwrap = (v,d=0) => {
        if (d > 12) return null;
        if (v === null || typeof v !== "object") return v;
        if (Array.isArray(v)) return v.map(x => unwrap(x, d+1));
        if ("_rawValue" in v && "__v_isRef" in v) return unwrap(v._rawValue, d+1);
        const out = {};
        for (const k of Object.keys(v)) {
          if (k.startsWith("__v_") || k === "dep") continue;
          try { out[k] = unwrap(v[k], d+1); } catch {}
        }
        return out;
      };
      const u = unwrap(window.__INITIAL_STATE__?.user) || {};
      const idx = (u.activeTab || {}).index;
      return (u.notes || [])[idx] || [];
    }
  ' | "${PY[@]}" "${PY_DIR}/dump_list.py" > "$out"
  echo "[+] wrote $(wc -l < "$out") notes to ${out}"
}

# ----- enrich -------------------------------------------------------------

cmd_enrich() {
  local limit="${1:-30}"
  local in="${2:-${MODULE_DIR}/favorites-list.jsonl}"
  local out="${3:-${MODULE_DIR}/favorites-enriched.jsonl}"
  [[ -f "$in" ]] || die "input file not found: $in (run 'harvest' first)"
  attach_browser

  local pairs
  pairs="$("${PY[@]}" "${PY_DIR}/list_todo.py" "$in" "$out" "$limit")"
  local total
  total="$(printf '%s\n' "$pairs" | grep -c . || true)"
  echo "[+] enriching ${total} notes (skipping already-done)"

  local i=0
  while IFS=$'\t' read -r nid tok; do
    [[ -z "$nid" ]] && continue
    i=$((i + 1))
    local url="https://www.xiaohongshu.com/explore/${nid}?xsec_token=${tok}&xsec_source=pc_user"
    playwright-cli goto "$url" >/dev/null 2>&1 \
      || { echo "  [${i}/${total}] goto fail ${nid}"; continue; }

    local rec=""
    for try in 1 2 3 4 5; do
      rec="$(playwright-cli --raw eval "
        () => {
          const nid = '${nid}';
          const unwrap = (v,d=0) => {
            if (d > 12) return '[DEPTH]';
            if (v === null || typeof v !== 'object') return v;
            if (Array.isArray(v)) return v.map(x => unwrap(x, d+1));
            if ('_rawValue' in v && '__v_isRef' in v) return unwrap(v._rawValue, d+1);
            const out = {};
            for (const k of Object.keys(v)) {
              if (k.startsWith('__v_') || k === 'dep' || k === 'comments') continue;
              try { out[k] = unwrap(v[k], d+1); } catch {}
            }
            return out;
          };
          const det = window.__INITIAL_STATE__?.note?.noteDetailMap?.[nid];
          return det ? unwrap(det.note) : null;
        }
      " 2>/dev/null || true)"
      [[ -n "$rec" && "$rec" != "null" ]] && break
      sleep 0.4
    done

    if [[ -z "$rec" || "$rec" == "null" ]]; then
      printf '%s\n' "{\"note_id\":\"${nid}\",\"error\":\"no SSR detail\"}" >> "$out"
      echo "  [${i}/${total}] no SSR  ${nid}"
    else
      printf '%s' "$rec" | "${PY[@]}" "${PY_DIR}/slim_note.py" "$nid" "$tok" >> "$out"
      printf '  [%3d/%d] ok %s\n' "$i" "$total" "${nid: -8}"
    fi
    sleep "$(jitter)"
  done <<< "$pairs"

  echo "[+] done; ${out} now has $(wc -l < "$out") lines"
}

case "${1:-}" in
  harvest) shift; cmd_harvest "$@" ;;
  enrich)  shift; cmd_enrich  "$@" ;;
  *) cat <<EOF
usage: $0 <command> [args]

commands:
  harvest [OUT_JSONL]                    scroll favorites tab, record all notes
                                         (default out: ${MODULE_DIR}/favorites-list.jsonl)

  enrich  [LIMIT] [IN_JSONL] [OUT_JSONL] enrich up to LIMIT un-enriched notes
                                         defaults: 30,
                                                   ${MODULE_DIR}/favorites-list.jsonl,
                                                   ${MODULE_DIR}/favorites-enriched.jsonl

env:
  CDP_URL  (default: http://localhost:9222)
EOF
     exit 1 ;;
esac
