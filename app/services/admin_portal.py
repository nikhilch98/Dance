"""Admin portal authentication, account management, and visitor analytics."""

from __future__ import annotations

import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional
from urllib.parse import urlparse
from zoneinfo import ZoneInfo

import jwt
from bson import ObjectId
from fastapi import Cookie, Depends, Header, HTTPException, Request, status

from app.config.settings import get_settings
from utils.utils import get_mongo_client

IST = ZoneInfo("Asia/Kolkata")
ADMIN_COOKIE_NAME = "nachna_admin_session"
ADMIN_TOKEN_TYPE = "admin_portal"
ADMIN_TOKEN_TTL_DAYS = 7

# Bot User-Agent fragments excluded from visitor analytics
_BOT_KEYWORDS = (
    "bot",
    "crawler",
    "spider",
    "slurp",
    "bingpreview",
    "facebookexternalhit",
    "whatsapp",
    "telegrambot",
    "twitterbot",
    "linkedinbot",
    "headlesschrome",
    "lighthouse",
    "pagespeed",
    "uptime",
    "pingdom",
    "curl/",
    "wget/",
    "python-requests",
    "httpx",
    "go-http-client",
    "axios/",
)

# Simple in-memory login rate limiter: key -> list of epoch timestamps
_LOGIN_ATTEMPTS: Dict[str, List[float]] = {}
_MAX_LOGIN_ATTEMPTS = 12
_LOGIN_WINDOW_SECONDS = 900


def hash_password(password: str) -> str:
    """Hash password with Python stdlib scrypt + random 16-byte salt."""
    salt = secrets.token_bytes(16)
    dk = hashlib.scrypt(password.encode("utf-8"), salt=salt, n=16384, r=8, p=1, dklen=32)
    return f"scrypt${salt.hex()}${dk.hex()}"


def verify_password(password: str, stored_hash: str) -> bool:
    """Verify password against stored scrypt hash in constant time."""
    try:
        parts = stored_hash.split("$")
        if len(parts) != 3 or parts[0] != "scrypt":
            return False
        salt = bytes.fromhex(parts[1])
        expected = bytes.fromhex(parts[2])
        dk = hashlib.scrypt(password.encode("utf-8"), salt=salt, n=16384, r=8, p=1, dklen=32)
        return hmac.compare_digest(dk, expected)
    except Exception:
        return False


def generate_secure_password(length: int = 16) -> str:
    """Generate a readable, strong handoff password (no ambiguous chars like O/0/l/1)."""
    alphabet = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789!@#$"
    while True:
        pwd = "".join(secrets.choice(alphabet) for _ in range(length))
        if (
            any(c.islower() for c in pwd)
            and any(c.isupper() for c in pwd)
            and any(c.isdigit() for c in pwd)
            and any(c in "!@#$" for c in pwd)
        ):
            return pwd


def create_admin_portal_token(account: Dict[str, Any]) -> str:
    """Mint a signed JWT for an admin portal account."""
    settings = get_settings()
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(account["_id"]),
        "username": account["username"],
        "role": account["role"],
        "token_type": ADMIN_TOKEN_TYPE,
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(days=ADMIN_TOKEN_TTL_DAYS)).timestamp()),
    }
    return jwt.encode(payload, settings.secret_key, algorithm=settings.algorithm)


def check_login_rate_limit(key: str) -> None:
    """Prevent brute-force attacks on /admin/api/portal/login."""
    now = datetime.now(timezone.utc).timestamp()
    cutoff = now - _LOGIN_WINDOW_SECONDS
    recent = [ts for ts in _LOGIN_ATTEMPTS.get(key, []) if ts > cutoff]
    if len(recent) >= _MAX_LOGIN_ATTEMPTS:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many login attempts. Please wait 15 minutes and try again.",
        )
    recent.append(now)
    _LOGIN_ATTEMPTS[key] = recent


def clear_login_rate_limit(key: str) -> None:
    _LOGIN_ATTEMPTS.pop(key, None)


def _accounts_col():
    return get_mongo_client()["dance_app"]["admin_accounts"]


def _visits_col():
    return get_mongo_client()["dance_app"]["web_visits"]


def serialize_account(doc: Dict[str, Any]) -> Dict[str, Any]:
    """Return safe JSON-serializable account dict (never exposes password_hash)."""
    return {
        "id": str(doc["_id"]),
        "username": doc["username"],
        "name": doc.get("name") or doc["username"],
        "role": doc.get("role", "admin"),
        "studio_ids": list(doc.get("studio_ids") or []),
        "artist_ids": list(doc.get("artist_ids") or []),
        "is_active": bool(doc.get("is_active", True)),
        "notes": doc.get("notes") or "",
        "created_at": doc.get("created_at").isoformat() if isinstance(doc.get("created_at"), datetime) else doc.get("created_at"),
        "last_login_at": doc.get("last_login_at").isoformat() if isinstance(doc.get("last_login_at"), datetime) else doc.get("last_login_at"),
    }


def get_account_by_id(account_id: str) -> Optional[Dict[str, Any]]:
    try:
        oid = ObjectId(account_id)
    except Exception:
        return None
    return _accounts_col().find_one({"_id": oid})


def get_account_by_username(username: str) -> Optional[Dict[str, Any]]:
    clean = (username or "").strip().lower()
    if not clean:
        return None
    return _accounts_col().find_one({"username": clean})


def create_admin_account(
    username: str,
    name: str,
    role: str = "admin",
    password: Optional[str] = None,
    studio_ids: Optional[List[str]] = None,
    artist_ids: Optional[List[str]] = None,
    notes: str = "",
    created_by: Optional[str] = None,
) -> Dict[str, Any]:
    """Create a new super_admin or scoped admin account; returns (account, plain_password)."""
    clean_user = (username or "").strip().lower()
    if not clean_user or len(clean_user) < 3 or len(clean_user) > 48:
        raise ValueError("Username must be between 3 and 48 characters")
    if role not in ("super_admin", "admin"):
        raise ValueError("Role must be 'super_admin' or 'admin'")
    if _accounts_col().find_one({"username": clean_user}):
        raise ValueError(f"Username '{clean_user}' already exists")

    plain_password = (password or "").strip() or generate_secure_password(14)
    if len(plain_password) < 8:
        raise ValueError("Password must be at least 8 characters")

    now = datetime.now(timezone.utc)
    doc = {
        "username": clean_user,
        "name": (name or clean_user).strip(),
        "role": role,
        "password_hash": hash_password(plain_password),
        "studio_ids": sorted({s.strip() for s in (studio_ids or []) if s and s.strip()}),
        "artist_ids": sorted({a.strip() for a in (artist_ids or []) if a and a.strip()}),
        "is_active": True,
        "notes": (notes or "").strip(),
        "created_by": created_by,
        "created_at": now,
        "updated_at": now,
        "last_login_at": None,
    }
    res = _accounts_col().insert_one(doc)
    doc["_id"] = res.inserted_id
    return {"account": serialize_account(doc), "password": plain_password}


def get_current_admin(
    authorization: Optional[str] = Header(None),
    session_cookie: Optional[str] = Cookie(None, alias=ADMIN_COOKIE_NAME),
) -> Dict[str, Any]:
    """FastAPI dependency: authenticate admin portal session from HttpOnly cookie or Bearer JWT."""
    token = None
    if authorization and authorization.lower().startswith("bearer "):
        token = authorization.split(" ", 1)[1].strip()
    elif session_cookie:
        token = session_cookie.strip()

    if not token:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Authentication required")

    settings = get_settings()
    try:
        payload = jwt.decode(token, settings.secret_key, algorithms=[settings.algorithm])
    except jwt.PyJWTError:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Session expired or invalid")

    if payload.get("token_type") != ADMIN_TOKEN_TYPE:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid admin token type")

    account = get_account_by_id(payload.get("sub", ""))
    if not account or not account.get("is_active", True):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Admin account inactive or removed")

    return account


def require_super_admin(admin: Dict[str, Any] = Depends(get_current_admin)) -> Dict[str, Any]:
    """FastAPI dependency: restrict endpoint to super_admin accounts only."""
    if admin.get("role") != "super_admin":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Super admin access required")
    return admin


def can_manage_studio(admin: Dict[str, Any], studio_id: str) -> bool:
    if admin.get("role") == "super_admin":
        return True
    return studio_id in (admin.get("studio_ids") or [])


def can_manage_artist(admin: Dict[str, Any], artist_id: str) -> bool:
    if admin.get("role") == "super_admin":
        return True
    return artist_id in (admin.get("artist_ids") or [])


def can_manage_workshop(admin: Dict[str, Any], workshop_doc: Dict[str, Any]) -> bool:
    if admin.get("role") == "super_admin":
        return True
    studio_ids = set(admin.get("studio_ids") or [])
    artist_ids = set(admin.get("artist_ids") or [])
    if workshop_doc.get("studio_id") in studio_ids:
        return True
    doc_artists = set(workshop_doc.get("artist_id_list") or [])
    if artist_ids and (doc_artists & artist_ids):
        return True
    return False


# ---- Lightweight Privacy-Friendly Visitor Analytics ----

def _client_ip_from_request(request: Request) -> str:
    headers = request.headers
    for hdr in ("cf-connecting-ip", "x-real-ip", "x-forwarded-for"):
        val = headers.get(hdr)
        if val:
            return val.split(",")[0].strip()
    return request.client.host if request.client else "unknown"


def _classify_page(path: str) -> Optional[tuple]:
    """Return (page_type, entity_id) for tracked public HTML pages, or None to skip."""
    if path in ("/", "/marketing"):
        return ("home", None)
    if path.startswith("/web/artist/"):
        entity = path[len("/web/artist/"):].strip("/")
        if entity and "/" not in entity:
            return ("artist", entity)
        return None
    if path.startswith("/web/admin"):
        return None
    if path.startswith("/web/"):
        entity = path[len("/web/"):].strip("/")
        if entity and "/" not in entity:
            return ("studio", entity)
        return None
    if path == "/bundles" or path.startswith("/bundles/"):
        return ("bundles", path[len("/bundles/"):].strip("/") or None)
    if path in ("/support", "/privacy-policy", "/terms-of-service"):
        return ("info", path.strip("/"))
    return None


def record_web_visit(request: Request, status_code: int) -> None:
    """Record a single public page visit (non-blocking, anonymized, bot-filtered)."""
    try:
        if request.method != "GET" or status_code >= 400:
            return
        path = request.url.path
        classified = _classify_page(path)
        if not classified:
            return

        ua = (request.headers.get("user-agent") or "").strip()
        ua_low = ua.lower()
        if not ua or any(k in ua_low for k in _BOT_KEYWORDS):
            return

        # Skip prefetch/non-HTML asset requests
        sec_purpose = (request.headers.get("sec-purpose") or request.headers.get("purpose") or "").lower()
        if "prefetch" in sec_purpose:
            return

        page_type, entity_id = classified
        ip = _client_ip_from_request(request)
        now_utc = datetime.now(timezone.utc)
        day_ist = now_utc.astimezone(IST).strftime("%Y-%m-%d")

        settings = get_settings()
        secret_prefix = (settings.secret_key or "nachna")[:16]
        daily_hash = hashlib.sha256(f"{secret_prefix}|{day_ist}|{ip}|{ua[:120]}".encode("utf-8")).hexdigest()[:20]
        anon_id = hashlib.sha256(f"{secret_prefix}|anon|{ip}|{ua[:120]}".encode("utf-8")).hexdigest()[:20]

        device = "mobile" if any(m in ua_low for m in ("iphone", "android", "mobile", "ipad")) else "desktop"
        city = (request.headers.get("cf-ipcity") or request.query_params.get("city") or "").strip()[:60] or None
        country = (request.headers.get("cf-ipcountry") or "").strip()[:8] or None

        ref = (request.headers.get("referer") or "").strip()
        ref_host = "Direct"
        if ref:
            try:
                host = (urlparse(ref).netloc or "").lower().lstrip("www.")
                if host and host not in ("nachna.com", "127.0.0.1", "localhost"):
                    ref_host = host[:80]
            except Exception:
                pass

        _visits_col().insert_one({
            "ts": now_utc,
            "day": day_ist,
            "path": path[:180],
            "page_type": page_type,
            "entity_id": entity_id,
            "city": city,
            "country": country,
            "device": device,
            "referrer": ref_host,
            "visitor_hash": daily_hash,
            "anon_id": anon_id,
        })
    except Exception:
        # Analytics must never break or slow down user requests
        pass


def get_analytics_summary(days: int = 30) -> Dict[str, Any]:
    """Aggregate visitor, unique visitor, top pages, city, device, and inventory metrics."""
    days = max(1, min(days, 90))
    client = get_mongo_client()
    visits = client["dance_app"]["web_visits"]
    discovery = client["discovery"]
    dance_app = client["dance_app"]

    now_utc = datetime.now(timezone.utc)
    now_ist = now_utc.astimezone(IST)
    today_str = now_ist.strftime("%Y-%m-%d")
    since_7d = now_utc - timedelta(days=7)
    since_30d = now_utc - timedelta(days=days)

    def _counts_for(match_filter: Dict[str, Any]) -> Dict[str, int]:
        pipe = [
            {"$match": match_filter},
            {
                "$group": {
                    "_id": None,
                    "views": {"$sum": 1},
                    "uniques": {"$addToSet": "$anon_id"},
                }
            },
            {"$project": {"_id": 0, "views": 1, "unique_visitors": {"$size": "$uniques"}}},
        ]
        res = list(visits.aggregate(pipe))
        return res[0] if res else {"views": 0, "unique_visitors": 0}

    today_stats = _counts_for({"day": today_str})
    last_7d_stats = _counts_for({"ts": {"$gte": since_7d}})
    period_stats = _counts_for({"ts": {"$gte": since_30d}})
    all_time_stats = _counts_for({})

    # Daily trend for last 14 days (IST)
    trend_days = [(now_ist - timedelta(days=i)).strftime("%Y-%m-%d") for i in range(13, -1, -1)]
    trend_pipe = [
        {"$match": {"day": {"$in": trend_days}}},
        {
            "$group": {
                "_id": "$day",
                "views": {"$sum": 1},
                "uniques": {"$addToSet": "$visitor_hash"},
            }
        },
        {"$project": {"day": "$_id", "views": 1, "unique_visitors": {"$size": "$uniques"}}},
    ]
    trend_map = {row["day"]: row for row in visits.aggregate(trend_pipe)}
    daily_trend = [
        {
            "day": d,
            "views": trend_map.get(d, {}).get("views", 0),
            "unique_visitors": trend_map.get(d, {}).get("unique_visitors", 0),
        }
        for d in trend_days
    ]

    # Lookup studio & artist display names
    studio_names = {s["studio_id"]: s.get("studio_name", s["studio_id"]) for s in discovery["studios"].find({}, {"studio_id": 1, "studio_name": 1})}
    artist_names = {a["artist_id"]: a.get("artist_name", a["artist_id"]) for a in discovery["artists_v2"].find({}, {"artist_id": 1, "artist_name": 1})}

    def _top_group(match: Dict[str, Any], group_field: str, limit: int = 8) -> List[Dict[str, Any]]:
        pipe = [
            {"$match": match},
            {
                "$group": {
                    "_id": f"${group_field}",
                    "views": {"$sum": 1},
                    "uniques": {"$addToSet": "$anon_id"},
                }
            },
            {"$project": {"key": "$_id", "views": 1, "unique_visitors": {"$size": "$uniques"}}},
            {"$sort": {"views": -1}},
            {"$limit": limit},
        ]
        return [r for r in visits.aggregate(pipe) if r.get("key")]

    top_studios_raw = _top_group({"ts": {"$gte": since_30d}, "page_type": "studio", "entity_id": {"$ne": None}}, "entity_id", 8)
    top_studios = [
        {
            "id": r["key"],
            "name": studio_names.get(r["key"], r["key"]),
            "views": r["views"],
            "unique_visitors": r["unique_visitors"],
        }
        for r in top_studios_raw
    ]

    top_artists_raw = _top_group({"ts": {"$gte": since_30d}, "page_type": "artist", "entity_id": {"$ne": None}}, "entity_id", 8)
    top_artists = [
        {
            "id": r["key"],
            "name": artist_names.get(r["key"], r["key"]),
            "views": r["views"],
            "unique_visitors": r["unique_visitors"],
        }
        for r in top_artists_raw
    ]

    top_cities = _top_group({"ts": {"$gte": since_30d}, "city": {"$ne": None}}, "city", 8)
    top_referrers = _top_group({"ts": {"$gte": since_30d}}, "referrer", 8)
    device_split = _top_group({"ts": {"$gte": since_30d}}, "device", 4)
    page_types = _top_group({"ts": {"$gte": since_30d}}, "page_type", 6)

    # Platform live inventory metrics
    active_workshops = discovery["workshops_v2"].count_documents({"is_archived": {"$ne": True}, "event_type": {"$in": ["workshop", "intensive"]}})
    admin_managed_workshops = discovery["workshops_v2"].count_documents({"is_archived": {"$ne": True}, "managed_by_admin": True})
    total_studios = discovery["studios"].count_documents({})
    total_artists = discovery["artists_v2"].count_documents({})
    total_app_users = dance_app["users"].count_documents({})
    paid_orders = dance_app["orders"].count_documents({"status": "paid"})
    total_admins = dance_app["admin_accounts"].count_documents({"is_active": True})

    return {
        "period_days": days,
        "today": today_stats,
        "last_7d": last_7d_stats,
        "period": period_stats,
        "all_time": all_time_stats,
        "daily_trend": daily_trend,
        "top_studios": top_studios,
        "top_artists": top_artists,
        "top_cities": top_cities,
        "top_referrers": top_referrers,
        "devices": device_split,
        "page_types": page_types,
        "inventory": {
            "active_workshops": active_workshops,
            "admin_managed_workshops": admin_managed_workshops,
            "total_studios": total_studios,
            "total_artists": total_artists,
            "total_app_users": total_app_users,
            "paid_orders": paid_orders,
            "active_admins": total_admins,
        },
    }
