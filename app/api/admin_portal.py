"""Admin portal REST API routes (/admin/api/portal/*)."""

from __future__ import annotations

import re
import time
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from pydantic import BaseModel, Field

from app.config.locations import DEFAULT_CITY, STUDIO_DEFAULT_AREAS, list_configured_cities, normalize_city_slug
from app.services.admin_portal import (
    ADMIN_COOKIE_NAME,
    ADMIN_TOKEN_TTL_DAYS,
    can_manage_artist,
    can_manage_studio,
    can_manage_workshop,
    check_login_rate_limit,
    clear_login_rate_limit,
    create_admin_account,
    create_admin_portal_token,
    generate_secure_password,
    get_account_by_id,
    get_account_by_username,
    get_analytics_summary,
    get_current_admin,
    hash_password,
    require_super_admin,
    serialize_account,
    verify_password,
)
from utils.utils import cache, generate_uuid, get_mongo_client

router = APIRouter()


# ---- Request Schemas ----

class LoginPayload(BaseModel):
    username: str
    password: str


class ChangePasswordPayload(BaseModel):
    current_password: str
    new_password: str = Field(..., min_length=8, max_length=128)


class CreateAccountPayload(BaseModel):
    username: str = Field(..., min_length=3, max_length=48)
    name: str = Field(..., min_length=1, max_length=80)
    role: str = "admin"
    password: Optional[str] = None
    studio_ids: List[str] = []
    artist_ids: List[str] = []
    notes: str = ""


class UpdateAccountPayload(BaseModel):
    name: Optional[str] = None
    role: Optional[str] = None
    studio_ids: Optional[List[str]] = None
    artist_ids: Optional[List[str]] = None
    is_active: Optional[bool] = None
    notes: Optional[str] = None


class ResetPasswordPayload(BaseModel):
    new_password: Optional[str] = None


class WorkshopPayload(BaseModel):
    studio_id: str
    song: str = Field(..., min_length=1, max_length=140)
    by: Optional[str] = None
    artist_id_list: List[str] = []
    date: str  # YYYY-MM-DD
    start_time: str  # e.g. "05:00 PM" or "17:00"
    end_time: Optional[str] = None
    pricing_info: Optional[str] = ""
    payment_link: str = Field(..., min_length=1, max_length=500)
    payment_link_type: str = "url"
    event_type: str = "workshop"
    choreo_insta_link: Optional[str] = None
    city: Optional[str] = None


class UpdateStudioPayload(BaseModel):
    studio_name: Optional[str] = None
    area: Optional[str] = None
    city: Optional[str] = None
    instagram_link: Optional[str] = None


class UpdateArtistPayload(BaseModel):
    artist_name: Optional[str] = None
    instagram_link: Optional[str] = None
    artist_aliases: Optional[List[str]] = None


class CreateArtistQuickPayload(BaseModel):
    artist_id: str = Field(..., min_length=2, max_length=64)
    artist_name: str = Field(..., min_length=1, max_length=100)
    instagram_link: Optional[str] = None


# ---- Helpers ----

def _normalize_time_12h(raw: Optional[str]) -> Optional[str]:
    """Convert '17:00', '5:00 pm', '05:00 PM' into canonical 'HH:MM AM/PM'."""
    if not raw or not raw.strip():
        return None
    s = raw.strip().upper()
    m12 = re.match(r"^(\d{1,2})(?::(\d{2}))?\s*(AM|PM)$", s)
    if m12:
        h = int(m12.group(1))
        mi = int(m12.group(2) or "0")
        ap = m12.group(3)
        if 1 <= h <= 12 and 0 <= mi <= 59:
            return f"{h:02d}:{mi:02d} {ap}"
    m24 = re.match(r"^(\d{1,2}):(\d{2})$", s)
    if m24:
        h = int(m24.group(1))
        mi = int(m24.group(2))
        if 0 <= h <= 23 and 0 <= mi <= 59:
            ap = "PM" if h >= 12 else "AM"
            h12 = h % 12 or 12
            return f"{h12:02d}:{mi:02d} {ap}"
    raise HTTPException(status_code=400, detail=f"Invalid time format '{raw}'. Use HH:MM (24h) or HH:MM AM/PM.")


def _parse_date_ymd(date_str: str) -> tuple:
    try:
        dt = datetime.strptime(date_str.strip(), "%Y-%m-%d")
        return dt.year, dt.month, dt.day
    except Exception:
        raise HTTPException(status_code=400, detail="Date must be in YYYY-MM-DD format")


def _serialize_workshop(doc: Dict[str, Any], studio_map: Dict[str, Dict[str, Any]], artist_map: Dict[str, str]) -> Dict[str, Any]:
    td = (doc.get("time_details") or [{}])[0] or {}
    y, m, d = td.get("year"), td.get("month"), td.get("day")
    date_iso = f"{int(y):04d}-{int(m):02d}-{int(d):02d}" if (y and m and d) else ""
    sid = doc.get("studio_id", "")
    st = studio_map.get(sid, {})
    aids = list(doc.get("artist_id_list") or [])
    artist_names = [artist_map.get(a, a) for a in aids]
    return {
        "id": str(doc["_id"]),
        "uuid": doc.get("uuid") or str(doc["_id"]),
        "studio_id": sid,
        "studio_name": st.get("studio_name") or sid,
        "city": normalize_city_slug(doc.get("city") or st.get("city")) or DEFAULT_CITY,
        "song": doc.get("song") or "",
        "by": doc.get("by") or (", ".join(artist_names) if artist_names else ""),
        "artist_id_list": aids,
        "artist_names": artist_names,
        "date": date_iso,
        "start_time": td.get("start_time") or "",
        "end_time": td.get("end_time") or "",
        "pricing_info": doc.get("pricing_info") or "",
        "payment_link": doc.get("payment_link") or "",
        "payment_link_type": doc.get("payment_link_type") or "url",
        "event_type": doc.get("event_type") or "workshop",
        "choreo_insta_link": doc.get("choreo_insta_link") or "",
        "managed_by_admin": bool(doc.get("managed_by_admin", False)),
        "updated_at": doc.get("updated_at"),
        "updated_by_admin": doc.get("updated_by_admin") or doc.get("created_by_admin"),
    }


def _set_session_cookie(response: Response, request: Request, token: str) -> None:
    is_https = request.url.scheme == "https" or request.headers.get("x-forwarded-proto") == "https"
    response.set_cookie(
        key=ADMIN_COOKIE_NAME,
        value=token,
        max_age=ADMIN_TOKEN_TTL_DAYS * 86400,
        httponly=True,
        samesite="lax",
        secure=is_https,
        path="/",
    )


# ---- Auth Endpoints ----

@router.post("/login")
async def portal_login(payload: LoginPayload, request: Request, response: Response):
    """Authenticate an admin portal user with username + password."""
    clean_user = (payload.username or "").strip().lower()
    client_ip = (request.headers.get("cf-connecting-ip") or (request.client.host if request.client else "unknown")).strip()
    rate_key = f"{client_ip}:{clean_user}"
    check_login_rate_limit(rate_key)

    account = get_account_by_username(clean_user)
    if not account or not account.get("is_active", True) or not verify_password(payload.password, account.get("password_hash", "")):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid username or password")

    clear_login_rate_limit(rate_key)
    now = datetime.now(timezone.utc)
    get_mongo_client()["dance_app"]["admin_accounts"].update_one(
        {"_id": account["_id"]},
        {"$set": {"last_login_at": now}},
    )
    account["last_login_at"] = now

    token = create_admin_portal_token(account)
    _set_session_cookie(response, request, token)
    return {"success": True, "account": serialize_account(account)}


@router.post("/logout")
async def portal_logout(response: Response):
    """Clear admin portal session cookie."""
    response.delete_cookie(key=ADMIN_COOKIE_NAME, path="/")
    return {"success": True}


@router.get("/me")
async def portal_me(admin: Dict[str, Any] = Depends(get_current_admin)):
    """Return current admin profile, scopes, and reference dropdown lists."""
    client = get_mongo_client()
    all_studios = [
        {
            "id": s["studio_id"],
            "name": s.get("studio_name") or s["studio_id"],
            "city": normalize_city_slug(s.get("city")) or DEFAULT_CITY,
            "area": s.get("area") or STUDIO_DEFAULT_AREAS.get(s["studio_id"]) or "",
            "instagram_link": s.get("instagram_link") or "",
        }
        for s in client["discovery"]["studios"].find({}).sort("studio_name", 1)
    ]
    all_artists = [
        {
            "id": a["artist_id"],
            "name": a.get("artist_name") or a["artist_id"],
            "instagram_link": a.get("instagram_link") or "",
            "aliases": list(a.get("artist_aliases") or []),
        }
        for a in client["discovery"]["artists_v2"].find({}).sort("artist_name", 1)
    ]

    is_super = admin.get("role") == "super_admin"
    allowed_studios = all_studios if is_super else [s for s in all_studios if s["id"] in (admin.get("studio_ids") or [])]
    allowed_artists = all_artists if is_super else [a for a in all_artists if a["id"] in (admin.get("artist_ids") or [])]

    return {
        "account": serialize_account(admin),
        "allowed_studios": allowed_studios,
        "allowed_artists": allowed_artists,
        "all_studios": all_studios,
        "all_artists": all_artists,
        "cities": list_configured_cities(),
    }


@router.post("/change-password")
async def portal_change_password(
    payload: ChangePasswordPayload,
    admin: Dict[str, Any] = Depends(get_current_admin),
):
    """Allow any logged-in admin to change their own password."""
    if not verify_password(payload.current_password, admin.get("password_hash", "")):
        raise HTTPException(status_code=400, detail="Current password is incorrect")
    get_mongo_client()["dance_app"]["admin_accounts"].update_one(
        {"_id": admin["_id"]},
        {"$set": {"password_hash": hash_password(payload.new_password), "updated_at": datetime.now(timezone.utc)}},
    )
    return {"success": True, "message": "Password updated successfully"}


# ---- Super Admin Analytics ----

@router.get("/analytics")
async def portal_analytics(days: int = 30, _admin: Dict[str, Any] = Depends(require_super_admin)):
    """Super admin visitor, unique visitor, top page, city, and platform metrics."""
    return get_analytics_summary(days=days)


# ---- Super Admin Account Management ----

@router.get("/accounts")
async def portal_list_accounts(_admin: Dict[str, Any] = Depends(require_super_admin)):
    """List all admin portal accounts."""
    docs = list(get_mongo_client()["dance_app"]["admin_accounts"].find({}).sort("created_at", -1))
    return {"accounts": [serialize_account(d) for d in docs]}


@router.post("/accounts")
async def portal_create_account(
    payload: CreateAccountPayload,
    super_admin: Dict[str, Any] = Depends(require_super_admin),
):
    """Manually create a normal (or super) admin account and return hand-off credentials."""
    try:
        result = create_admin_account(
            username=payload.username,
            name=payload.name,
            role=payload.role,
            password=payload.password,
            studio_ids=payload.studio_ids,
            artist_ids=payload.artist_ids,
            notes=payload.notes,
            created_by=super_admin["username"],
        )
        return {"success": True, **result}
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))


@router.put("/accounts/{account_id}")
async def portal_update_account(
    account_id: str,
    payload: UpdateAccountPayload,
    super_admin: Dict[str, Any] = Depends(require_super_admin),
):
    """Update an admin account's scopes, status, or name."""
    target = get_account_by_id(account_id)
    if not target:
        raise HTTPException(status_code=404, detail="Admin account not found")
    if str(target["_id"]) == str(super_admin["_id"]) and payload.is_active is False:
        raise HTTPException(status_code=400, detail="You cannot deactivate your own super admin account")
    if str(target["_id"]) == str(super_admin["_id"]) and payload.role == "admin":
        raise HTTPException(status_code=400, detail="You cannot downgrade your own super admin role")

    updates: Dict[str, Any] = {"updated_at": datetime.now(timezone.utc)}
    if payload.name is not None:
        updates["name"] = payload.name.strip()
    if payload.role is not None:
        if payload.role not in ("super_admin", "admin"):
            raise HTTPException(status_code=400, detail="Invalid role")
        updates["role"] = payload.role
    if payload.studio_ids is not None:
        updates["studio_ids"] = sorted({s.strip() for s in payload.studio_ids if s and s.strip()})
    if payload.artist_ids is not None:
        updates["artist_ids"] = sorted({a.strip() for a in payload.artist_ids if a and a.strip()})
    if payload.is_active is not None:
        updates["is_active"] = bool(payload.is_active)
    if payload.notes is not None:
        updates["notes"] = payload.notes.strip()

    col = get_mongo_client()["dance_app"]["admin_accounts"]
    col.update_one({"_id": target["_id"]}, {"$set": updates})
    updated = col.find_one({"_id": target["_id"]})
    return {"success": True, "account": serialize_account(updated)}


@router.post("/accounts/{account_id}/reset-password")
async def portal_reset_password(
    account_id: str,
    payload: ResetPasswordPayload = ResetPasswordPayload(),
    _super_admin: Dict[str, Any] = Depends(require_super_admin),
):
    """Reset an admin account's password and return the new hand-off password."""
    target = get_account_by_id(account_id)
    if not target:
        raise HTTPException(status_code=404, detail="Admin account not found")

    new_pwd = (payload.new_password or "").strip() or generate_secure_password(14)
    if len(new_pwd) < 8:
        raise HTTPException(status_code=400, detail="Password must be at least 8 characters")

    get_mongo_client()["dance_app"]["admin_accounts"].update_one(
        {"_id": target["_id"]},
        {"$set": {"password_hash": hash_password(new_pwd), "updated_at": datetime.now(timezone.utc)}},
    )
    return {"success": True, "username": target["username"], "password": new_pwd}


@router.delete("/accounts/{account_id}")
async def portal_delete_account(
    account_id: str,
    super_admin: Dict[str, Any] = Depends(require_super_admin),
):
    """Delete an admin account."""
    target = get_account_by_id(account_id)
    if not target:
        raise HTTPException(status_code=404, detail="Admin account not found")
    if str(target["_id"]) == str(super_admin["_id"]):
        raise HTTPException(status_code=400, detail="You cannot delete your own super admin account")

    get_mongo_client()["dance_app"]["admin_accounts"].delete_one({"_id": target["_id"]})
    return {"success": True}


# ---- Scoped Workshop CRUD ----

@router.get("/workshops")
async def portal_list_workshops(
    studio_id: Optional[str] = None,
    city: Optional[str] = None,
    admin: Dict[str, Any] = Depends(get_current_admin),
):
    """List active workshops manageable by this admin."""
    client = get_mongo_client()
    db = client["discovery"]
    studio_map = {s["studio_id"]: s for s in db["studios"].find({})}
    artist_map = {a["artist_id"]: a.get("artist_name") or a["artist_id"] for a in db["artists_v2"].find({})}

    clauses: List[Dict[str, Any]] = [{"is_archived": {"$ne": True}}]
    if admin.get("role") != "super_admin":
        s_ids = list(admin.get("studio_ids") or [])
        a_ids = list(admin.get("artist_ids") or [])
        scope_or = []
        if s_ids:
            scope_or.append({"studio_id": {"$in": s_ids}})
        if a_ids:
            scope_or.append({"artist_id_list": {"$in": a_ids}})
        if not scope_or:
            return {"workshops": []}
        clauses.append({"$or": scope_or})

    if studio_id:
        clauses.append({"studio_id": studio_id})
    if city:
        norm_city = normalize_city_slug(city)
        if norm_city == DEFAULT_CITY:
            clauses.append({"$or": [{"city": DEFAULT_CITY}, {"city": {"$exists": False}}, {"city": None}]})
        elif norm_city:
            clauses.append({"city": norm_city})

    q = clauses[0] if len(clauses) == 1 else {"$and": clauses}
    docs = list(db["workshops_v2"].find(q))
    items = [_serialize_workshop(d, studio_map, artist_map) for d in docs]
    items.sort(key=lambda x: (x["date"] or "9999-99-99", x["start_time"]))
    return {"workshops": items}


@router.post("/workshops")
async def portal_create_workshop(
    payload: WorkshopPayload,
    admin: Dict[str, Any] = Depends(get_current_admin),
):
    """Create a workshop within the admin's allowed studio or artist scope."""
    client = get_mongo_client()
    db = client["discovery"]

    studio = db["studios"].find_one({"studio_id": payload.studio_id})
    if not studio:
        raise HTTPException(status_code=400, detail=f"Studio '{payload.studio_id}' does not exist")

    artist_ids = [a.strip() for a in payload.artist_id_list if a and a.strip()]
    if admin.get("role") != "super_admin":
        allowed_studio = can_manage_studio(admin, payload.studio_id)
        allowed_artist = bool(set(artist_ids) & set(admin.get("artist_ids") or []))
        if not (allowed_studio or allowed_artist):
            raise HTTPException(
                status_code=403,
                detail="You can only add workshops for your assigned studio(s) or assigned artist profile(s).",
            )

    year, month, day = _parse_date_ymd(payload.date)
    start_t = _normalize_time_12h(payload.start_time)
    end_t = _normalize_time_12h(payload.end_time) if payload.end_time else None
    if not start_t:
        raise HTTPException(status_code=400, detail="Start time is required")

    city_slug = normalize_city_slug(payload.city or studio.get("city")) or DEFAULT_CITY
    by_text = (payload.by or "").strip()
    if not by_text and artist_ids:
        artist_docs = list(db["artists_v2"].find({"artist_id": {"$in": artist_ids}}, {"artist_name": 1}))
        by_text = " x ".join([a.get("artist_name", "").lower() for a in artist_docs if a.get("artist_name")])

    choreo_link = (payload.choreo_insta_link or "").strip() or None
    event_type = payload.event_type if payload.event_type in ("workshop", "intensive", "regulars") else "workshop"
    pay_type = payload.payment_link_type if payload.payment_link_type in ("url", "whatsapp", "nachna") else "url"

    doc = {
        "payment_link": payload.payment_link.strip(),
        "payment_link_type": pay_type,
        "studio_id": payload.studio_id,
        "city": city_slug,
        "uuid": f"{payload.studio_id}/admin-{generate_uuid()[:10]}",
        "event_type": event_type,
        "time_details": [
            {
                "day": day,
                "month": month,
                "year": year,
                "start_time": start_t,
                "end_time": end_t,
            }
        ],
        "by": by_text.lower() if by_text else None,
        "song": payload.song.strip().lower(),
        "pricing_info": (payload.pricing_info or "").strip() or None,
        "artist_id_list": artist_ids,
        "updated_at": time.time(),
        "version": 1,
        "choreo_insta_link": choreo_link,
        "is_archived": False,
        "managed_by_admin": True,
        "created_by_admin": admin["username"],
        "updated_by_admin": admin["username"],
    }
    res = db["workshops_v2"].insert_one(doc)
    doc["_id"] = res.inserted_id
    cache.clear()

    studio_map = {studio["studio_id"]: studio}
    artist_map = {a["artist_id"]: a.get("artist_name") or a["artist_id"] for a in db["artists_v2"].find({"artist_id": {"$in": artist_ids}})}
    return {"success": True, "workshop": _serialize_workshop(doc, studio_map, artist_map)}


@router.put("/workshops/{mongo_id}")
async def portal_update_workshop(
    mongo_id: str,
    payload: WorkshopPayload,
    admin: Dict[str, Any] = Depends(get_current_admin),
):
    """Edit an existing workshop within the admin's allowed scope."""
    try:
        oid = ObjectId(mongo_id)
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid workshop ID")

    db = get_mongo_client()["discovery"]
    existing = db["workshops_v2"].find_one({"_id": oid})
    if not existing:
        raise HTTPException(status_code=404, detail="Workshop not found")

    if not can_manage_workshop(admin, existing):
        raise HTTPException(status_code=403, detail="You do not have permission to edit this workshop")

    studio = db["studios"].find_one({"studio_id": payload.studio_id})
    if not studio:
        raise HTTPException(status_code=400, detail=f"Studio '{payload.studio_id}' does not exist")

    artist_ids = [a.strip() for a in payload.artist_id_list if a and a.strip()]
    if admin.get("role") != "super_admin":
        allowed_studio = can_manage_studio(admin, payload.studio_id)
        allowed_artist = bool(set(artist_ids) & set(admin.get("artist_ids") or []))
        if not (allowed_studio or allowed_artist):
            raise HTTPException(status_code=403, detail="Updated workshop must remain within your assigned studio or artist scope")

    year, month, day = _parse_date_ymd(payload.date)
    start_t = _normalize_time_12h(payload.start_time)
    end_t = _normalize_time_12h(payload.end_time) if payload.end_time else None

    city_slug = normalize_city_slug(payload.city or studio.get("city")) or DEFAULT_CITY
    by_text = (payload.by or "").strip()
    if not by_text and artist_ids:
        artist_docs = list(db["artists_v2"].find({"artist_id": {"$in": artist_ids}}, {"artist_name": 1}))
        by_text = " x ".join([a.get("artist_name", "").lower() for a in artist_docs if a.get("artist_name")])

    choreo_link = (payload.choreo_insta_link or "").strip() or None
    event_type = payload.event_type if payload.event_type in ("workshop", "intensive", "regulars") else "workshop"
    pay_type = payload.payment_link_type if payload.payment_link_type in ("url", "whatsapp", "nachna") else "url"

    updates = {
        "studio_id": payload.studio_id,
        "city": city_slug,
        "song": payload.song.strip().lower(),
        "by": by_text.lower() if by_text else None,
        "artist_id_list": artist_ids,
        "time_details": [
            {
                "day": day,
                "month": month,
                "year": year,
                "start_time": start_t,
                "end_time": end_t,
            }
        ],
        "pricing_info": (payload.pricing_info or "").strip() or None,
        "payment_link": payload.payment_link.strip(),
        "payment_link_type": pay_type,
        "event_type": event_type,
        "choreo_insta_link": choreo_link,
        "updated_at": time.time(),
        "managed_by_admin": True,
        "updated_by_admin": admin["username"],
    }
    db["workshops_v2"].update_one({"_id": oid}, {"$set": updates})
    updated = db["workshops_v2"].find_one({"_id": oid})
    cache.clear()

    studio_map = {studio["studio_id"]: studio}
    artist_map = {a["artist_id"]: a.get("artist_name") or a["artist_id"] for a in db["artists_v2"].find({"artist_id": {"$in": artist_ids}})}
    return {"success": True, "workshop": _serialize_workshop(updated, studio_map, artist_map)}


@router.delete("/workshops/{mongo_id}")
async def portal_delete_workshop(
    mongo_id: str,
    admin: Dict[str, Any] = Depends(get_current_admin),
):
    """Archive/remove a workshop within the admin's allowed scope."""
    try:
        oid = ObjectId(mongo_id)
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid workshop ID")

    db = get_mongo_client()["discovery"]
    existing = db["workshops_v2"].find_one({"_id": oid})
    if not existing:
        raise HTTPException(status_code=404, detail="Workshop not found")
    if not can_manage_workshop(admin, existing):
        raise HTTPException(status_code=403, detail="You do not have permission to remove this workshop")

    db["workshops_v2"].update_one(
        {"_id": oid},
        {"$set": {"is_archived": True, "updated_at": time.time(), "updated_by_admin": admin["username"]}},
    )
    cache.clear()
    return {"success": True}


# ---- Scoped Studio & Artist Page Editing ----

@router.put("/studios/{studio_id}")
async def portal_update_studio(
    studio_id: str,
    payload: UpdateStudioPayload,
    admin: Dict[str, Any] = Depends(get_current_admin),
):
    """Update studio profile fields (name, neighborhood area, city, Instagram link)."""
    if not can_manage_studio(admin, studio_id):
        raise HTTPException(status_code=403, detail="You do not have permission to edit this studio")

    db = get_mongo_client()["discovery"]
    existing = db["studios"].find_one({"studio_id": studio_id})
    if not existing:
        raise HTTPException(status_code=404, detail="Studio not found")

    updates: Dict[str, Any] = {}
    if payload.studio_name is not None and payload.studio_name.strip():
        updates["studio_name"] = payload.studio_name.strip()
    if payload.area is not None:
        updates["area"] = payload.area.strip()
    if payload.city is not None:
        norm = normalize_city_slug(payload.city)
        if norm:
            updates["city"] = norm
    if payload.instagram_link is not None and payload.instagram_link.strip():
        updates["instagram_link"] = payload.instagram_link.strip()

    if updates:
        db["studios"].update_one({"studio_id": studio_id}, {"$set": updates})
        if "city" in updates:
            db["workshops_v2"].update_many({"studio_id": studio_id, "is_archived": {"$ne": True}}, {"$set": {"city": updates["city"]}})
        cache.clear()

    updated = db["studios"].find_one({"studio_id": studio_id})
    return {
        "success": True,
        "studio": {
            "id": updated["studio_id"],
            "name": updated.get("studio_name"),
            "area": updated.get("area") or "",
            "city": normalize_city_slug(updated.get("city")) or DEFAULT_CITY,
            "instagram_link": updated.get("instagram_link") or "",
        },
    }


@router.put("/artists/{artist_id}")
async def portal_update_artist(
    artist_id: str,
    payload: UpdateArtistPayload,
    admin: Dict[str, Any] = Depends(get_current_admin),
):
    """Update artist profile fields (name, Instagram link, aliases)."""
    if not can_manage_artist(admin, artist_id):
        raise HTTPException(status_code=403, detail="You do not have permission to edit this artist")

    db = get_mongo_client()["discovery"]
    existing = db["artists_v2"].find_one({"artist_id": artist_id})
    if not existing:
        raise HTTPException(status_code=404, detail="Artist not found")

    updates: Dict[str, Any] = {}
    if payload.artist_name is not None and payload.artist_name.strip():
        updates["artist_name"] = payload.artist_name.strip()
    if payload.instagram_link is not None and payload.instagram_link.strip():
        updates["instagram_link"] = payload.instagram_link.strip()
    if payload.artist_aliases is not None:
        updates["artist_aliases"] = [a.strip() for a in payload.artist_aliases if a and a.strip()]

    if updates:
        db["artists_v2"].update_one({"artist_id": artist_id}, {"$set": updates})
        cache.clear()

    updated = db["artists_v2"].find_one({"artist_id": artist_id})
    return {
        "success": True,
        "artist": {
            "id": updated["artist_id"],
            "name": updated.get("artist_name"),
            "instagram_link": updated.get("instagram_link") or "",
            "aliases": list(updated.get("artist_aliases") or []),
        },
    }


@router.post("/artists")
async def portal_create_artist(
    payload: CreateArtistQuickPayload,
    admin: Dict[str, Any] = Depends(get_current_admin),
):
    """Add a choreographer profile (available to super admins and studio admins)."""
    if admin.get("role") != "super_admin" and not (admin.get("studio_ids") or []):
        raise HTTPException(status_code=403, detail="Only super admins or studio admins can create new artist profiles")

    clean_id = re.sub(r"[^a-z0-9._-]+", "", payload.artist_id.strip().lower())
    if len(clean_id) < 2:
        raise HTTPException(status_code=400, detail="Artist ID (Instagram handle) must be at least 2 characters")

    db = get_mongo_client()["discovery"]
    if db["artists_v2"].find_one({"artist_id": clean_id}):
        raise HTTPException(status_code=409, detail=f"Artist '{clean_id}' already exists")

    insta = (payload.instagram_link or "").strip() or f"https://www.instagram.com/{clean_id}/"
    doc = {
        "artist_id": clean_id,
        "artist_name": payload.artist_name.strip(),
        "artist_aliases": [],
        "instagram_link": insta,
        "image_url": None,
    }
    db["artists_v2"].insert_one(doc)
    cache.clear()
    return {
        "success": True,
        "artist": {
            "id": clean_id,
            "name": doc["artist_name"],
            "instagram_link": insta,
            "aliases": [],
        },
    }
