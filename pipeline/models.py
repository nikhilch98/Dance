"""Typed Pydantic models and deterministic normalizers for Pipeline v2.

The LLM extracts clean semantic fields (ISO dates, 24h times, integer INR prices,
raw artist names). Deterministic Python code handles all formatting, timezone
filtering, combo pricing formatting, and backward-compatible MongoDB document
generation for `discovery.workshops_v2`.
"""

from __future__ import annotations

from datetime import date, datetime
import re
from typing import Any, Dict, List, Literal, Optional
from pydantic import BaseModel, Field
import pytz

IST = pytz.timezone("Asia/Kolkata")


# --- LLM Structured Extraction Schema ---

class RawDateSlot(BaseModel):
    date_iso: str = Field(
        ...,
        description="Calendar date in YYYY-MM-DD format (infer year closest to today; never push a past date into next year).",
    )
    start_time_24h: Optional[str] = Field(
        None,
        description="Start time in 24-hour HH:MM format, e.g. '17:00' for 5 PM, '11:00' for 11 AM.",
    )
    end_time_24h: Optional[str] = Field(
        None,
        description="End time in 24-hour HH:MM format if stated or computable from duration, else null.",
    )


class PriceTier(BaseModel):
    label: Optional[str] = Field(
        None,
        description="Short tier label if tiered, e.g. 'Early Bird', 'First 15', 'Regular', 'OTS', 'Single', or null for flat pricing.",
    )
    price_inr: int = Field(..., description="Base price in Indian Rupees as an integer (exclude GST/service/platform fees).")
    sold_out: bool = Field(False, description="True if this specific tier is marked sold out / closed.")


class RawSession(BaseModel):
    song: Optional[str] = Field(None, description="Song or routine title (not a combo/bundle name).")
    artists: List[str] = Field(default_factory=list, description="List of individual choreographer names teaching this session.")
    dates: List[RawDateSlot] = Field(default_factory=list, description="Date and time slots for this session.")
    tiers: List[PriceTier] = Field(default_factory=list, description="Single-session pricing tiers in order.")
    combo_price_inr: Optional[int] = Field(None, description="Discounted combo/bundle price in INR if page offers a combo.")
    combo_label: Optional[str] = Field(None, description="Short combo label if present, e.g. 'Both Sessions' or 'Both Classes'.")
    artist_instagram_urls: List[str] = Field(default_factory=list, description="Instagram profile URLs or @handles for the choreographer(s) if visible on page.")


class RawExtraction(BaseModel):
    is_valid: bool = Field(..., description="True if page has at least one valid upcoming bookable dance session in the studio's city.")
    invalid_reason: Optional[str] = Field(None, description="Brief reason when is_valid=false (e.g. 'past event', 'booking unavailable', 'wrong city').")
    needs_vision: bool = Field(
        False,
        description="Set true ONLY if critical info (song, date, time, or price) is missing from text and likely only visible inside an image/poster.",
    )
    event_type: Literal["workshop", "intensive", "regulars"] = Field("workshop")
    sessions: List[RawSession] = Field(default_factory=list)


# --- Studio Config Model ---

class StudioSpec(BaseModel):
    id: str
    slug: str
    name: str
    city: str = "bengaluru"
    city_label: str = "Bengaluru (Bangalore)"
    area: str = "Bengaluru"
    start_url: str
    fetch_mode: Literal["http", "browser", "sitemap_xml"] = "browser"
    wait_for_regex: Optional[str] = None
    link_regex: str
    link_prefix: str = ""
    uuid_segment: int = -1
    sitemap_recent_days: int = 30
    sitemap_max_links: int = 25
    sitemap_min_fallback_links: int = 3
    hints: str = ""


# --- Deterministic Normalizers ---

_EMOJI_RE = re.compile(
    "["
    "\U0001F300-\U0001FAFF"
    "\U00002600-\U000027BF"
    "\U0000FE00-\U0000FE0F"
    "\u200d"
    "]+",
    flags=re.UNICODE,
)


def clean_text(value: Optional[str]) -> Optional[str]:
    if not value:
        return None
    cleaned = _EMOJI_RE.sub("", value)
    cleaned = re.sub(r"\s+", " ", cleaned).strip().lower()
    return cleaned or None


def normalize_time_24h_to_12h(value: Optional[str]) -> Optional[str]:
    """Convert '17:00' or '5:30 pm' deterministically to '05:00 PM'."""
    if not value:
        return None
    s = value.strip().upper()
    # Already 12-hour format?
    m12 = re.match(r"^(\d{1,2})(?::(\d{2}))?\s*(AM|PM)$", s)
    if m12:
        hr = int(m12.group(1))
        mn = int(m12.group(2) or 0)
        ampm = m12.group(3)
        if 1 <= hr <= 12 and 0 <= mn <= 59:
            return f"{hr:02d}:{mn:02d} {ampm}"
        return None
    # 24-hour format HH:MM
    m24 = re.match(r"^(\d{1,2}):(\d{2})(?::\d{2})?$", s)
    if m24:
        hr = int(m24.group(1))
        mn = int(m24.group(2))
        if 0 <= hr <= 23 and 0 <= mn <= 59:
            ampm = "AM" if hr < 12 else "PM"
            hr12 = hr % 12 or 12
            return f"{hr12:02d}:{mn:02d} {ampm}"
    return None


def parse_iso_date(date_iso: str) -> Optional[date]:
    if not date_iso:
        return None
    m = re.match(r"^(\d{4})-(\d{1,2})-(\d{1,2})$", date_iso.strip())
    if not m:
        return None
    try:
        return date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
    except ValueError:
        return None


def format_pricing_info(tiers: List[PriceTier], combo_price_inr: Optional[int], combo_label: Optional[str]) -> Optional[str]:
    lines: List[str] = []
    # Deduplicate identical (label, price) pairs while preserving order
    seen = set()
    valid_tiers = [t for t in tiers if t.price_inr and t.price_inr > 0]
    for t in valid_tiers:
        lbl = (t.label or "").strip()
        key = (lbl.lower(), t.price_inr)
        if key in seen:
            continue
        seen.add(key)
        if lbl and (
            len(valid_tiers) > 1
            or combo_price_inr
            or lbl.lower() not in ("flat", "standard", "base", "single")
        ):
            suffix = " [Sold Out]" if t.sold_out else ""
            lines.append(f"₹{t.price_inr} ({lbl}){suffix}")
        else:
            suffix = " [Sold Out]" if t.sold_out else ""
            lines.append(f"₹{t.price_inr}{suffix}")

    if combo_price_inr and combo_price_inr > 0:
        c_lbl = (combo_label or "Both Sessions").strip()
        lines.append(f"{c_lbl}: ₹{combo_price_inr}")

    return "\n".join(lines) if lines else None


def normalize_artist_by(artists: List[str]) -> Optional[str]:
    parts: List[str] = []
    for raw in artists:
        # Split combined strings like "A & B", "A x B", "A ft. B" ONLY outside parentheses
        # so "Twin Me Not (Antra & Aanchal)" stays intact.
        sub = re.split(
            r"\s+(?:x|×|&|and|feat\.?|featuring|ft\.?|with)\s+(?![^()]*\))",
            raw.strip(),
            flags=re.IGNORECASE,
        )
        for p in sub:
            c = clean_text(p)
            if c and c not in parts:
                parts.append(c)
    return " x ".join(parts) if parts else None


def make_workshop_uuid(studio: StudioSpec, link: str) -> str:
    clean_link = link.rstrip("/")
    segments = clean_link.split("/")
    try:
        slug = segments[studio.uuid_segment]
    except IndexError:
        slug = segments[-1]
    return f"{studio.id}/{slug}"


def build_workshop_docs(
    studio: StudioSpec,
    link: str,
    extraction: RawExtraction,
    artist_matcher: Any,
    choreo_links_map: Dict[tuple, str],
    content_hash: str,
    extraction_mode: str,
    today_ist: Optional[date] = None,
) -> tuple[List[Dict[str, Any]], List[str], List[tuple[str, Optional[str]]]]:
    """Convert a validated RawExtraction into production `workshops_v2` documents.

    Returns: (docs, past_reasons, missing_artists)
    """
    today = today_ist or datetime.now(IST).date()
    uuid = make_workshop_uuid(studio, link)
    docs: List[Dict[str, Any]] = []
    past_reasons: List[str] = []
    missing_artists: List[tuple[str, Optional[str]]] = []

    for sess in extraction.sessions:
        time_details: List[Dict[str, Any]] = []
        session_dates: List[date] = []

        for slot in sess.dates:
            dt = parse_iso_date(slot.date_iso)
            if dt is None:
                continue
            session_dates.append(dt)
            time_details.append(
                {
                    "day": dt.day,
                    "month": dt.month,
                    "year": dt.year,
                    "start_time": normalize_time_24h_to_12h(slot.start_time_24h),
                    "end_time": normalize_time_24h_to_12h(slot.end_time_24h),
                }
            )

        if not time_details:
            continue

        # Drop past single-day workshops (for multi-day intensives, keep if last date >= today)
        relevant_date = session_dates[0] if extraction.event_type == "workshop" else max(session_dates)
        if relevant_date < today:
            past_reasons.append(f"past event - {relevant_date.isoformat()}")
            continue

        song = clean_text(sess.song)
        by_str = normalize_artist_by(sess.artists)
        matched_ids = artist_matcher.match(sess.artists, sess.artist_instagram_urls)
        pricing_info = format_pricing_info(sess.tiers, sess.combo_price_inr, sess.combo_label)

        choreo_link = None
        if song and matched_ids:
            choreo_link = choreo_links_map.get((song, tuple(sorted(matched_ids))))

        if not matched_ids:
            missing_artists.append((link, by_str))

        docs.append(
            {
                "payment_link": link,
                "payment_link_type": "url",
                "studio_id": studio.id,
                "city": studio.city,
                "uuid": uuid,
                "event_type": extraction.event_type,
                "time_details": time_details,
                "by": by_str,
                "song": song,
                "pricing_info": pricing_info,
                "pricing_tiers": [t.model_dump() for t in sess.tiers],
                "combo_price_inr": sess.combo_price_inr,
                "artist_id_list": sorted(matched_ids),
                "updated_at": datetime.now(IST).timestamp(),
                "version": 1,
                "choreo_insta_link": choreo_link,
                "is_archived": False,
                "content_hash": content_hash,
                "extraction_mode": extraction_mode,
                "pipeline_version": 2,
            }
        )

    return docs, past_reasons, missing_artists
