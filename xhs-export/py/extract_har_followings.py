#!/usr/bin/env python3
"""Read a Stream/Charles HAR file and emit followings as JSONL to stdout.

Usage:
    python extract_har_followings.py path/to/capture.har [OUT_JSONL]

If OUT_JSONL is given, also appends to that file (dedup by id against existing
records). Without OUT_JSONL, only prints summary stats.
"""
import json
import sys
from pathlib import Path


def _slim(u: dict) -> dict:
    return {
        "id": u.get("id", ""),
        "nickname": u.get("nickname", ""),
        "rid": u.get("rid", ""),
        "desc": (u.get("desc") or "").strip(),
        "follow_time": u.get("follow_time", 0),
        "follow_status": u.get("follow_status", 0),
    }


def extract(har_path: str) -> list[dict]:
    with open(har_path, encoding="utf-8") as f:
        har = json.load(f)

    seen_ids: set[str] = set()
    users: list[dict] = []

    for entry in har["log"]["entries"]:
        url = entry["request"]["url"]
        if "user_cache/follow/cache" not in url:
            continue
        body = entry["response"]["content"].get("text", "")
        if not body:
            continue
        try:
            data = json.loads(body)
        except json.JSONDecodeError:
            continue
        for u in data.get("data", {}).get("users", []):
            uid = u.get("id")
            if uid and uid not in seen_ids:
                seen_ids.add(uid)
                users.append(_slim(u))

    return users


def main() -> None:
    if len(sys.argv) < 2:
        print("usage: extract_har_followings.py <HAR_FILE> [OUT_JSONL]", file=sys.stderr)
        sys.exit(1)

    har_path = sys.argv[1]
    out_path = sys.argv[2] if len(sys.argv) >= 3 else None

    users = extract(har_path)
    print(f"[+] HAR contained {len(users)} unique followings", file=sys.stderr)

    if out_path:
        # Load existing ids to avoid duplicates
        existing: set[str] = set()
        p = Path(out_path)
        if p.exists():
            for line in p.read_text().splitlines():
                line = line.strip()
                if line:
                    try:
                        existing.add(json.loads(line)["id"])
                    except (json.JSONDecodeError, KeyError):
                        pass

        new_users = [u for u in users if u["id"] not in existing]
        with open(out_path, "a", encoding="utf-8") as f:
            for u in new_users:
                f.write(json.dumps(u, ensure_ascii=False) + "\n")

        total = len(existing) + len(new_users)
        print(f"[+] wrote {len(new_users)} new records ({total} total) → {out_path}", file=sys.stderr)
    else:
        for u in users:
            print(json.dumps(u, ensure_ascii=False))


if __name__ == "__main__":
    main()
