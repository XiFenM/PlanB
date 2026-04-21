#!/usr/bin/env bash
# xhs-followings.sh — export Xiaohongshu following list from a mobile HAR capture.
#
# The XHS web app does not expose the following list API; only the mobile app
# (iOS/Android) does, via a mobile-signed endpoint that cannot be replicated
# from a desktop browser.
#
# Workflow:
#   1. On iPhone, open Stream (or Charles/mitmproxy) with HTTPS decryption enabled.
#   2. Open the XHS app → Your Profile → 关注 tab → scroll to the very bottom.
#   3. Export the capture as a HAR file and transfer it to this server.
#   4. Run:  ./xhs-export/xhs-followings.sh extract path/to/capture.har
#
# Usage:
#   ./xhs-export/xhs-followings.sh extract <HAR_FILE> [OUT_JSONL]
#   ./xhs-export/xhs-followings.sh          (print this help)

set -euo pipefail

cd "$(dirname "$(realpath "$0")")/.."

MODULE_DIR="xhs-export"
PY_DIR="${MODULE_DIR}/py"
PY=( uv run --quiet python )

die() { echo "error: $*" >&2; exit 1; }

# ----- extract ---------------------------------------------------------------
# Parse a mobile-app HAR file and write followings to JSONL.

cmd_extract() {
  local har="${1:-}"
  local out="${2:-${MODULE_DIR}/followings.jsonl}"
  [[ -n "$har" ]] || die "HAR file path required"
  [[ -f "$har" ]] || die "HAR file not found: $har"

  "${PY[@]}" "${PY_DIR}/extract_har_followings.py" "$har" "$out"
  echo "[+] followings saved to ${out}"
}

case "${1:-}" in
  extract) shift; cmd_extract "$@" ;;
  *)
    cat <<EOF
usage: $0 <command> [args]

commands:
  extract <HAR_FILE> [OUT_JSONL]    parse mobile HAR capture and write
                                    following list to JSONL
                                    (default out: ${MODULE_DIR}/followings.jsonl)

how to capture the HAR:
  1. Install Stream (iOS) or Charles/mitmproxy on your phone.
  2. Enable HTTPS decryption / install the CA certificate.
  3. Open the XHS app → your profile → 关注 tab.
  4. Scroll all the way to the bottom (loads all ${MODULE_DIR} followings).
  5. Export the session as a .har file and copy it to this server.
  6. Run this script with the 'extract' command.
EOF
    exit 1
    ;;
esac
