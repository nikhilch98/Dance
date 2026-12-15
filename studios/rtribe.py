"""RTribe Dance and Wellness Space (beinrtribe) API workshop scraper.

Fetches published workshops directly from the public RTribe REST API
(https://admin.rtribednw.in/api/workshops and /api/workshops/{id}) without
requiring Selenium or screenshot-based AI extraction.
"""

from datetime import datetime
import re
import time
from typing import Any, Dict, List, Optional, Set, Tuple

import pytz
import requests

from .base_studio import BaseStudio, ScrapeError, StudioConfig


IST = pytz.timezone("Asia/Kolkata")

MONTH_MAP = {
    "jan": 1, "january": 1,
    "feb": 2, "february": 2,
    "mar": 3, "march": 3,
    "apr": 4, "april": 4,
    "may": 5,
    "jun": 6, "june": 6,
    "jul": 7, "july": 7,
    "aug": 8, "august": 8,
    "sep": 9, "sept": 9, "september": 9,
    "oct": 10, "october": 10,
    "nov": 11, "november": 11,
    "dec": 12, "december": 12,
}


def _to_12h(time_str: Optional[str]) -> Optional[str]:
    """Convert 24h 'HH:MM' or 'HH:MM:SS' string to 'HH:MM AM/PM'."""
    if not time_str:
        return None
    s = str(time_str).strip()
    m = re.match(r"^(\d{1,2}):(\d{2})(?::\d{2})?$", s)
    if not m:
        return s
    hour, minute = int(m.group(1)), int(m.group(2))
    period = "AM" if hour < 12 else "PM"
    hour12 = hour % 12 or 12
    return f"{hour12:02d}:{minute:02d} {period}"


def _parse_iso_ymd(date_str: Optional[str]) -> Optional[Tuple[int, int, int]]:
    if not date_str:
        return None
    m = re.match(r"^(\d{4})-(\d{2})-(\d{2})", str(date_str).strip())
    if not m:
        return None
    return int(m.group(1)), int(m.group(2)), int(m.group(3))


def _parse_embedded_date(text: str, default_year: int) -> Optional[Tuple[int, int, int]]:
    """Extract dates like '20th Dec' or '19th December' embedded in song titles."""
    m = re.search(
        r"\b(\d{1,2})(?:st|nd|rd|th)?\s+(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|"
        r"jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b",
        text,
        flags=re.IGNORECASE,
    )
    if not m:
        return None
    day = int(m.group(1))
    month = MONTH_MAP[m.group(2).lower()]
    return default_year, month, day


def _clean_song_name(raw_name: str) -> str:
    """Strip embedded date labels and redundant workshop prefixes from song names."""
    s = (raw_name or "").strip()
    # Leading date like "18th Dec - Alfaaz"
    s = re.sub(
        r"^\d{1,2}(?:st|nd|rd|th)?\s+[A-Za-z]+\s*[-–:|]\s*",
        "",
        s,
        flags=re.IGNORECASE,
    )
    # Trailing date like "O Re Piya - 19th December" or "Pungi | 19th Dec"
    s = re.sub(
        r"\s*[-–:|]\s*\d{1,2}(?:st|nd|rd|th)?\s+[A-Za-z]+(?:\s+\d{4})?$",
        "",
        s,
        flags=re.IGNORECASE,
    )
    # Optional leading style label like "Heels Choreography- Raindance"
    s = re.sub(r"^[A-Za-z\s]+choreography\s*[-–:]\s*", "", s, flags=re.IGNORECASE)
    return re.sub(r"\s+", " ", s).strip()


def _extract_artist_from_title(title: str) -> Optional[str]:
    """Infer choreographer name from title when API artist_name is blank."""
    t = (title or "").strip()
    if not t:
        return None
    # "Heels Pop-Up Classes with Varsha Rajesh"
    m = re.search(r"\bwith\s+([A-Za-z][A-Za-z\s.&'-]{1,45})$", t, flags=re.IGNORECASE)
    if m:
        return m.group(1).strip()
    # "Trishala's Semi-Classical Workshop"
    m = re.match(r"^([A-Za-z][A-Za-z\s.&-]{1,40})[’']s\b", t)
    if m:
        return m.group(1).strip()
    # "Christmas Dance Riot | Mackly x Rtribe" -> "Mackly x Rtribe"
    if "|" in t:
        rhs = t.split("|", 1)[1].strip()
        if rhs:
            return rhs
    return None


def _is_party_only_event(workshop: Dict[str, Any]) -> bool:
    """Exclude non-workshop social/potluck party events."""
    title_l = (workshop.get("title") or "").lower()
    has_songs = bool(workshop.get("songs"))
    has_artist = bool((workshop.get("artist_name") or "").strip())
    if not has_songs and not has_artist and "party" in title_l and not any(
        kw in title_l for kw in ("workshop", "class", "choreo", "dance", "intensive")
    ):
        return True
    return False


def _format_pricing(
    tiers: Optional[List[Dict[str, Any]]],
    base_price: Any,
    multi_song_combos: Optional[List[Dict[str, Any]]] = None,
    eligible_song_count: int = 1,
) -> Optional[str]:
    lines: List[str] = []
    valid_tiers = [t for t in (tiers or []) if t.get("price") is not None]
    for tier in valid_tiers:
        price_int = int(round(float(tier["price"])))
        label = (tier.get("label") or "").strip()
        lines.append(f"₹{price_int} ({label})" if label else f"₹{price_int}")

    if not lines and base_price not in (None, ""):
        try:
            lines.append(f"₹{int(round(float(base_price)))}")
        except (TypeError, ValueError):
            pass

    if multi_song_combos and eligible_song_count >= 2:
        first_price = None
        if valid_tiers:
            first_price = float(valid_tiers[0]["price"])
        elif base_price not in (None, ""):
            try:
                first_price = float(base_price)
            except (TypeError, ValueError):
                first_price = None

        if first_price is not None:
            for combo in multi_song_combos:
                n_songs = int(combo.get("songs") or 0)
                if n_songs < 2 or n_songs > eligible_song_count:
                    continue
                discounts = combo.get("tier_discounts") or []
                if not discounts:
                    continue
                d0 = discounts[0]
                if d0.get("type") == "flat" and d0.get("value"):
                    combo_total = int(round(n_songs * first_price - float(d0["value"])))
                    if combo_total > 0:
                        label = "Both Sessions" if n_songs == 2 else f"{n_songs} Sessions Combo"
                        lines.append(f"{label}: ₹{combo_total}")

    return "\n".join(lines) if lines else None


def match_artists(artist_text: Optional[str], artists_data: List[Dict[str, Any]]) -> List[str]:
    """Match extracted choreographer string against discovery.artists_v2 records."""
    if not artist_text:
        return []
    norm = re.sub(r"\s+", " ", artist_text.strip().lower())
    matched: List[str] = []
    for art in artists_data:
        aid = art.get("artist_id")
        if not aid:
            continue
        candidates = [art.get("artist_name") or ""] + list(art.get("artist_aliases") or [])
        for cand in candidates:
            c = re.sub(r"\s+", " ", str(cand).strip().lower())
            if not c:
                continue
            if c == norm or re.search(rf"(?:^|\b){re.escape(c)}(?:\b|$)", norm):
                if aid not in matched:
                    matched.append(aid)
                break
    return sorted(matched)


class RtribeStudio(BaseStudio):
    """Direct JSON API scraper for RTribe Dance and Wellness Space."""

    API_BASE = "https://admin.rtribednw.in/api"

    def __init__(
        self,
        start_url: str = "https://rtribednw.in/",
        studio_id: str = "beinrtribe",
        regex_match_link: str = "https://rtribednw.in/workshop.html?id=",
        max_depth: int = 1,
    ):
        super().__init__(
            StudioConfig(
                start_url=start_url,
                studio_id=studio_id,
                regex_match_link=regex_match_link,
                max_depth=max_depth,
            )
        )

    def scrape_links(self) -> List[str]:
        """Return public booking links for all published RTribe workshops."""
        try:
            resp = requests.get(f"{self.API_BASE}/workshops", timeout=20)
            resp.raise_for_status()
            payload = resp.json()
            items = payload.get("data", payload) if isinstance(payload, dict) else payload
            links = [
                f"https://rtribednw.in/workshop.html?id={it['id']}"
                for it in items
                if it.get("id") and it.get("status") == "published"
            ]
            print(f"Found {len(links)} workshop links for {self.config.studio_id}")
            return links
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id}: {e}") from e

    def fetch_structured_workshops(
        self, artists_data: List[Dict[str, Any]], version: int = 1
    ) -> Tuple[List[Dict[str, Any]], Dict[str, str], Dict[str, str], Set[Tuple[str, Optional[str]]]]:
        """Fetch and normalize all upcoming workshops from RTribe's public API."""
        try:
            resp = requests.get(f"{self.API_BASE}/workshops", timeout=20)
            resp.raise_for_status()
            payload = resp.json()
            listing = payload.get("data", payload) if isinstance(payload, dict) else payload
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id} list fetch failed: {e}") from e

        published = [it for it in listing if it.get("id") and it.get("status") == "published"]
        if not published:
            raise ScrapeError(f"API returned 0 published workshops for {self.config.studio_id}")

        now_ist = datetime.now(IST)
        today_tuple = (now_ist.year, now_ist.month, now_ist.day)

        workshop_updates: List[Dict[str, Any]] = []
        ignored_links: Dict[str, str] = {}
        old_links: Dict[str, str] = {}
        missing_artists: Set[Tuple[str, Optional[str]]] = set()

        for item in published:
            wid = item["id"]
            link = f"https://rtribednw.in/workshop.html?id={wid}"
            try:
                det_resp = requests.get(f"{self.API_BASE}/workshops/{wid}", timeout=20)
                det_resp.raise_for_status()
                det_payload = det_resp.json()
                detail = det_payload.get("data", det_payload) if isinstance(det_payload, dict) and "data" in det_payload else det_payload
            except Exception as e:
                ignored_links[link] = f"error: failed to fetch RTribe workshop {wid}: {e}"
                continue

            if _is_party_only_event(detail):
                ignored_links[link] = "non-workshop social/party event"
                continue

            parent_ymd = _parse_iso_ymd(detail.get("date")) or today_tuple
            parent_year = parent_ymd[0]
            artist_raw = (detail.get("artist_name") or "").strip() or _extract_artist_from_title(detail.get("title") or "")
            artist_ids = match_artists(artist_raw, artists_data)

            raw_songs = detail.get("songs") or []
            # Exclude locked companion add-ons (e.g. Christmas Party with min_companion_sessions=1)
            real_songs = [
                s for s in raw_songs
                if int(s.get("min_companion_sessions") or 0) == 0
                and "christmas party" not in (s.get("name") or "").lower()
            ]
            eligible_combo_count = sum(1 for s in real_songs if s.get("combo_eligible", True))

            sessions_to_emit = real_songs if real_songs else [None]
            emitted_any = False

            for song_entry in sessions_to_emit:
                if song_entry is not None:
                    raw_name = song_entry.get("name") or detail.get("song_name") or detail.get("title") or ""
                    song_clean = _clean_song_name(raw_name)
                    song_dates = song_entry.get("dates") or []
                    ymd = (
                        (_parse_iso_ymd(song_dates[0]) if song_dates else None)
                        or _parse_embedded_date(raw_name, parent_year)
                        or parent_ymd
                    )
                    start_t = _to_12h(song_entry.get("start_time") or detail.get("start_time"))
                    end_t = _to_12h(song_entry.get("end_time") or detail.get("end_time"))
                    pricing = _format_pricing(
                        song_entry.get("tiers") or detail.get("price_tiers"),
                        song_entry.get("price") if song_entry.get("price") is not None else detail.get("price"),
                        detail.get("multi_song_combos"),
                        eligible_combo_count,
                    )
                else:
                    song_clean = _clean_song_name(detail.get("song_name") or detail.get("title") or "")
                    ymd = parent_ymd
                    start_t = _to_12h(detail.get("start_time"))
                    end_t = _to_12h(detail.get("end_time"))
                    pricing = _format_pricing(detail.get("price_tiers"), detail.get("price"))

                if ymd < today_tuple:
                    reason = f"past event - date was {ymd[2]}/{ymd[1]}/{ymd[0]}"
                    old_links[link] = reason
                    ignored_links[link] = reason
                    continue

                doc = {
                    "payment_link": link,
                    "payment_link_type": "url",
                    "studio_id": self.config.studio_id,
                    "city": self.config.city,
                    "uuid": f"{self.config.studio_id}/{wid}",
                    "event_type": "workshop",
                    "time_details": [
                        {
                            "day": ymd[2],
                            "month": ymd[1],
                            "year": ymd[0],
                            "start_time": start_t,
                            "end_time": end_t,
                        }
                    ],
                    "by": artist_raw.lower() if artist_raw else None,
                    "song": song_clean.lower() if song_clean else None,
                    "pricing_info": pricing,
                    "artist_id_list": artist_ids,
                    "updated_at": time.time(),
                    "version": version,
                    "choreo_insta_link": None,
                    "is_archived": False,
                }
                workshop_updates.append(doc)
                emitted_any = True
                if not artist_ids:
                    missing_artists.add((link, artist_raw))

            if not emitted_any and link not in ignored_links:
                ignored_links[link] = "no upcoming sessions"

        return workshop_updates, ignored_links, old_links, missing_artists
