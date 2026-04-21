"""Build a `(note_id, xsec_token)` worklist for enrichment.

argv[1] — input list JSONL (from harvest)
argv[2] — output JSONL of already-enriched notes (skipped)
argv[3] — LIMIT: max number of notes to emit

Emits up to LIMIT lines on stdout, each formatted as `<note_id>\t<xsec_token>`.
"""
import json
import sys


def main() -> None:
    in_path, out_path, limit = sys.argv[1], sys.argv[2], int(sys.argv[3])

    done: set[str] = set()
    try:
        with open(out_path, encoding="utf-8") as f:
            for line in f:
                try:
                    done.add(json.loads(line)["note_id"])
                except Exception:
                    pass
    except FileNotFoundError:
        pass

    count = 0
    with open(in_path, encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            row = json.loads(line)
            nid = row.get("note_id")
            tok = row.get("xsec_token", "")
            if not nid or nid in done:
                continue
            print(f"{nid}\t{tok}")
            count += 1
            if count >= limit:
                break


if __name__ == "__main__":
    main()
