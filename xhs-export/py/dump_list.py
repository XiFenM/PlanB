"""Project the Vue-store favorites array (read from stdin) into JSONL rows.

Each input item is the page-internal "note entry" shape (same fields we used to
get from /api/sns/web/v2/note/collect/page). Output a minimal, stable record
per line with only the fields the enrich step + downstream tools need.
"""
import json
import sys


def pick_user(card: dict) -> dict:
    u = card.get("user") or {}
    return {
        "user_id": u.get("userId"),
        "nickname": u.get("nickname") or u.get("nickName"),
        "avatar": u.get("avatar"),
        "xsec_token": u.get("xsecToken"),
    }


def main() -> None:
    for item in json.load(sys.stdin):
        card = item.get("noteCard") or item
        note_id = card.get("noteId") or item.get("id")
        if not note_id:
            continue
        interact = card.get("interactInfo") or {}
        row = {
            "note_id": note_id,
            "xsec_token": card.get("xsecToken") or item.get("xsecToken") or "",
            "display_title": card.get("displayTitle") or "",
            "type": card.get("type") or "",
            "cover": card.get("cover"),
            "user": pick_user(card),
            "interact_info": {
                "liked": interact.get("liked"),
                "liked_count": interact.get("likedCount"),
            },
        }
        print(json.dumps(row, ensure_ascii=False))


if __name__ == "__main__":
    main()
