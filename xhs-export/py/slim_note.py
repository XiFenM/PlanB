"""Project a single note's SSR detail JSON into a slim JSONL row.

argv[1] — note_id
argv[2] — xsec_token
stdin   — the unwrapped `noteDetailMap[nid].note` JSON object

Writes one JSON line to stdout.
"""
import json
import sys


def extract_video_url(video: dict) -> str | None:
    streams = ((video or {}).get("media") or {}).get("stream") or {}
    for codec in ("h264", "h265", "h266", "av1"):
        arr = streams.get(codec) or []
        if arr and isinstance(arr[0], dict) and arr[0].get("masterUrl"):
            return arr[0]["masterUrl"]
    return None


def main() -> None:
    nid, tok = sys.argv[1], sys.argv[2]
    note = json.load(sys.stdin) or {}
    user = note.get("user") or {}
    interact = note.get("interactInfo") or {}
    images = [
        (img.get("urlDefault") or img.get("url") or "")
        for img in (note.get("imageList") or [])
        if isinstance(img, dict)
    ]
    rec = {
        "note_id": nid,
        "type": note.get("type"),
        "title": note.get("title") or "",
        "desc": note.get("desc") or "",
        "time_ms": note.get("time"),
        "ip_location": note.get("ipLocation"),
        "author": {
            "user_id": user.get("userId"),
            "nickname": user.get("nickname"),
        },
        "images": images,
        "video_url": extract_video_url(note.get("video") or {}),
        "tag_list": [
            t.get("name")
            for t in (note.get("tagList") or [])
            if isinstance(t, dict)
        ],
        "interact": {
            "liked_count": interact.get("likedCount"),
            "collected_count": interact.get("collectedCount"),
            "comment_count": interact.get("commentCount"),
            "share_count": interact.get("shareCount"),
        },
        "source_url": (
            f"https://www.xiaohongshu.com/explore/{nid}"
            f"?xsec_token={tok}&xsec_source=pc_user"
        ),
        "xsec_token": tok,
    }
    print(json.dumps(rec, ensure_ascii=False))


if __name__ == "__main__":
    main()
