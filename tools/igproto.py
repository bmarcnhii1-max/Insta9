"""Executable spec (oracle) for the pure protocol logic mirrored in ObjC.

Algorithms follow instagrapi (current master): generate_jazoest,
generate_signature, parse/build Authorization Bearer IGT:2 header.
The iOS app implements the same functions in IGProtocol.m.
"""
import base64, json, urllib.parse

def jazoest(symbols: str) -> str:
    return "2" + str(sum(ord(c) for c in symbols))

def quote_plus(s: str) -> str:
    return urllib.parse.quote_plus(s)

def signed_body(data_json: str) -> str:
    return "signed_body=SIGNATURE." + quote_plus(data_json)

def build_authorization(authorization_data: dict) -> str:
    if not authorization_data:
        return ""
    b64 = base64.b64encode(json.dumps(authorization_data, separators=(",", ":")).encode()).decode()
    return "Bearer IGT:2:" + b64

def parse_authorization(header) -> dict:
    if not header:
        return {}
    try:
        b64part = header.rsplit(":", 1)[-1]
        if not b64part:
            return {}
        return json.loads(base64.b64decode(b64part))
    except Exception:
        return {}

def _collect_strings(obj, depth=0):
    out = []
    if depth > 5:
        return out
    if isinstance(obj, str):
        out.append(obj.lower())
    elif isinstance(obj, dict):
        for v in obj.values():
            out.extend(_collect_strings(v, depth + 1))
    elif isinstance(obj, (list, tuple)):
        for v in obj:
            out.extend(_collect_strings(v, depth + 1))
    return out

def extract_two_factor_identifier(obj) -> str:
    if isinstance(obj, dict):
        v = obj.get("two_factor_identifier")
        if isinstance(v, str) and v:
            return v
        for child in obj.values():
            found = extract_two_factor_identifier(child)
            if found:
                return found
    elif isinstance(obj, list):
        for child in obj:
            found = extract_two_factor_identifier(child)
            if found:
                return found
    return ""

def classify_error(obj, http_status: int) -> str:
    if http_status == 429:
        return "rate_limited"
    text = " " + " ".join(_collect_strings(obj))
    if "checkpoint" in text:
        return "checkpoint"
    if "two_factor" in text or "two_step" in text:
        return "two_factor"
    if "login_required" in text:
        return "login_required"
    if "bad_password" in text or "invalid_password" in text:
        return "bad_password"
    if "challenge" in text:
        return "challenge"
    if "feedback" in text or "please_wait" in text:
        return "rate_limited"
    return "api_error"

def _s(v):
    if isinstance(v, str):
        return v
    if isinstance(v, bool):
        return ""
    if isinstance(v, int):
        return str(v)
    return ""

def _i(v):
    return v if isinstance(v, int) and not isinstance(v, bool) else 0

def _pick_image(candidates):
    valid = [c for c in (candidates or []) if isinstance(c, dict) and isinstance(c.get("width"), int) and isinstance(c.get("url"), str)]
    if not valid:
        return "", 0, 0
    le = [c for c in valid if c["width"] <= 1080]
    pool = le if le else valid
    best = max(pool, key=lambda c: c["width"])
    return best.get("url", ""), best.get("width", 0), _i(best.get("height"))

def flatten_media(media: dict) -> dict:
    user = media.get("user") or {}
    cands = ((media.get("image_versions2") or {}).get("candidates")) or []
    url, w, h = _pick_image(cands)
    video_url = ""
    for v in (media.get("video_versions") or []):
        if isinstance(v, dict) and _s(v.get("url")):
            video_url = v["url"]
            if v.get("type") == 101:
                break
    caption = media.get("caption") or {}
    return {
        "pk": _s(media.get("pk")) or _s(media.get("id")).split("_")[0],
        "username": _s(user.get("username")),
        "image_url": url,
        "width": w, "height": h,
        "caption": _s(caption.get("text")) if isinstance(caption, dict) else "",
        "like_count": _i(media.get("like_count")),
        "is_video": media.get("media_type") == 2,
        "video_url": video_url,
    }

def flatten_user(user: dict) -> dict:
    if isinstance(user.get("user"), dict) and not user.get("pk") and not user.get("username"):
        user = user["user"]
    return {
        "pk": _s(user.get("pk")) or _s(user.get("id")),
        "username": _s(user.get("username")),
        "full_name": _s(user.get("full_name")),
        "profile_pic_url": _s(user.get("profile_pic_url")),
    }

def flatten_direct_thread(thread: dict) -> dict:
    users = thread.get("users") or []
    names = [_s(u.get("username")) for u in users if isinstance(u, dict)]
    title = _s(thread.get("thread_title")) or ", ".join(n for n in names if n)
    last = thread.get("last_permanent_item") or {}
    return {
        "thread_id": _s(thread.get("thread_id")),
        "title": title,
        "last_text": _s(last.get("text")) if isinstance(last, dict) else "",
    }

def timeline_feed_payload(reason="pull_to_refresh", max_id=None, uuid="", phone_id="",
                          timezone_offset="-14400", timezone_name="America/New_York",
                          client_session_id="", request_id="", bloks_versioning_id="",
                          now_ms="0") -> dict:
    data = {
        "app_start_time": now_ms,
        "has_camera_permission": "1",
        "feed_view_info": "[]",
        "client_recorded_request_time_ms": now_ms,
        "client_seen_store_media_list": "",
        "client_view_state_media_list": "[]",
        "device_timezone_name": timezone_name,
        "feed_reshare_info": "",
        "phone_id": phone_id,
        "reason": reason,
        "battery_level": 100,
        "timezone_offset": str(timezone_offset),
        "device_id": uuid,
        "include_attribution_ui_data": "true",
        "push_disabled": "true",
        "request_id": request_id,
        "request_build_time": now_ms,
        "_uuid": uuid,
        "is_charging": 1,
        "is_dark_mode": 1,
        "will_sound_on": 0,
        "session_id": client_session_id,
        "bloks_versioning_id": bloks_versioning_id,
        "is_pull_to_refresh": "1" if reason in ("pull_to_refresh", "auto_refresh") else "0",
    }
    if max_id:
        data["max_id"] = max_id
        data["reason"] = "pagination"
        data["organic_realtime_information"] = "[]"
        data["pagination_source"] = "feed_recs"
        data["triggered_by_visible_spinner"] = "false"
    return data
