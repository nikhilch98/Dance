"""Malang Dance Company (malangdancecompany) Supabase API workshop scraper — Delhi NCR.

Queries the public read-only Supabase REST endpoint used by
https://www.malangdancecompany.com/workshops without Selenium or AI extraction.
"""

from datetime import datetime, timedelta
import re
import time
from typing import Any, Dict, List, Optional, Set, Tuple

import pytz
import requests

from .base_studio import BaseStudio, ScrapeError, StudioConfig
from .rtribe import match_artists


IST = pytz.timezone("Asia/Kolkata")
HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    )
}

DEFAULT_SUPABASE_URL = "https://ejwshorrfipbdveosxmv.supabase.co"
DEFAULT_SUPABASE_KEY = "sb_publishable_lgx4RWoRcmj8qR_1x94xQg_0M8q-v-t"


def _discover_supabase_config(session: requests.Session, site_url: str) -> Tuple[str, str]:
    """Read the public Supabase URL and publishable key from Malang's frontend bundle."""
    try:
        home = session.get(site_url, timeout=15)
        home.raise_for_status()
        # Look for client-*.js asset
        bundles = re.findall(r'["\'](/assets/client-[^"\']+\.js)["\']', home.text)
        if not bundles:
            bundles = re.findall(r'["\'](/assets/[^"\']+\.js)["\']', home.text)[:5]
        for b in bundles:
            js_resp = session.get(f"{site_url.rstrip('/')}{b}", timeout=15)
            if not js_resp.ok:
                continue
            url_m = re.search(r"https://[a-z0-9]+\.supabase\.co", js_resp.text)
            key_m = re.search(
                r"(?:sb_publishable_[A-Za-z0-9_-]+|eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)",
                js_resp.text,
            )
            if url_m and key_m:
                return url_m.group(0), key_m.group(0)
    except Exception:
        pass
    return DEFAULT_SUPABASE_URL, DEFAULT_SUPABASE_KEY


def _extract_song(title: str) -> str:
    """'Sun Saathiya 2.0 — with Ryan' -> 'Sun Saathiya 2.0'."""
    s = (title or "").strip()
    s = re.split(r"\s*(?:—|–|-|\|)\s*(?:with|by)\b|\s+\b(?:with|by)\b", s, maxsplit=1, flags=re.IGNORECASE)[0]
    s = re.sub(r"\s+(?:choreo(?:graphy)?\s+)?workshop\b.*$", "", s, flags=re.IGNORECASE)
    return re.sub(r"\s+", " ", s).strip()


def _parse_time_from_row(row: Dict[str, Any]) -> Tuple[str, Optional[str]]:
    """Extract start/end 12h times from row fields or description, defaulting to TBA-safe slot."""
    desc = str(row.get("description") or "")
    raw_time = str(row.get("time") or row.get("start_time") or "")
    for src in (raw_time, desc):
        m = re.search(
            r"(\d{1,2}(?::\d{2})?\s*(?:AM|PM)?)\s*(?:-|–|—|to)\s*(\d{1,2}(?::\d{2})?\s*(?:AM|PM))",
            src,
            re.IGNORECASE,
        )
        if m:
            end_str = m.group(2).strip().upper()
            end_ampm = "PM" if "PM" in end_str else "AM"
            start_raw = m.group(1).strip().upper()
            if "AM" not in start_raw and "PM" not in start_raw:
                start_raw = f"{start_raw} {end_ampm}"
            s_m = re.match(r"(\d{1,2})(?::(\d{2}))?\s*(AM|PM)", start_raw)
            e_m = re.match(r"(\d{1,2})(?::(\d{2}))?\s*(AM|PM)", end_str)
            if s_m and e_m:
                return (
                    f"{int(s_m.group(1)):02d}:{int(s_m.group(2) or 0):02d} {s_m.group(3)}",
                    f"{int(e_m.group(1)):02d}:{int(e_m.group(2) or 0):02d} {e_m.group(3)}",
                )

    # Fallback: 4:00 PM + duration (e.g. "2 hours") if no explicit clock time is published yet
    dur_m = re.search(r"(\d+(?:\.\d+)?)\s*h", str(row.get("duration") or ""), re.IGNORECASE)
    hours = float(dur_m.group(1)) if dur_m else 2.0
    dt_start = datetime(2026, 1, 1, 16, 0)
    dt_end = dt_start + timedelta(minutes=int(round(hours * 60)))
    return dt_start.strftime("%I:%M %p"), dt_end.strftime("%I:%M %p")


def _format_pricing(fee: Any, description: str) -> Optional[str]:
    """Extract structured tiers from description or fall back to numeric `fee`."""
    tiers: List[str] = []
    if description:
        for m in re.finditer(
            r"(First\s+\d+|Early\s*Bird|After\s+that|Post\s+\d+|Standard|OTS|On\s+the\s+spot)\s*:\s*₹\s*([0-9,]+)",
            description,
            re.IGNORECASE,
        ):
            label = m.group(1).strip()
            amt = m.group(2).replace(",", "")
            if label.lower().startswith("first"):
                label = f"Early Bird ({label})"
            tiers.append(f"{label}: ₹{amt}")
    if tiers:
        return "\n".join(tiers)
    if fee is not None:
        try:
            n = int(round(float(fee)))
            if n > 0:
                return f"₹{n}"
        except (TypeError, ValueError):
            pass
    return None


class MalangStudio(BaseStudio):
    """Direct Supabase REST scraper for Malang Dance Company (Ashok Vihar, Delhi)."""

    SITE_URL = "https://www.malangdancecompany.com"
    WORKSHOPS_URL = "https://www.malangdancecompany.com/workshops"

    def __init__(self, studio_id: str = "malangdancecompany", city: str = "delhi-ncr"):
        config = StudioConfig(
            start_url=self.WORKSHOPS_URL,
            studio_id=studio_id,
            regex_match_link=self.WORKSHOPS_URL,
            max_depth=1,
            max_workers=1,
            city=city,
        )
        super().__init__(config)

    def scrape_links(self) -> List[str]:
        return [self.WORKSHOPS_URL]

    def fetch_structured_workshops(
        self, artists_data: List[Dict[str, Any]], version: int = 1
    ) -> Tuple[List[Dict[str, Any]], Dict[str, str], Dict[str, str], Set[Tuple[str, Optional[str]]]]:
        """Fetch active workshops from Malang's public Supabase table."""
        session = requests.Session()
        session.headers.update(HEADERS)
        sb_url, sb_key = _discover_supabase_config(session, self.SITE_URL)

        try:
            resp = session.get(
                f"{sb_url}/rest/v1/workshops?is_active=eq.true&order=date.asc",
                headers={"apikey": sb_key, "Authorization": f"Bearer {sb_key}"},
                timeout=20,
            )
            resp.raise_for_status()
            rows = resp.json()
            if not isinstance(rows, list):
                raise ValueError(f"Unexpected payload type: {type(rows)}")
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id} Supabase fetch failed: {e}") from e

        now_ist = datetime.now(IST)
        today_tuple = (now_ist.year, now_ist.month, now_ist.day)

        workshop_updates: List[Dict[str, Any]] = []
        ignored_links: Dict[str, str] = {}
        old_links: Dict[str, str] = {}
        missing_artists: Set[Tuple[str, Optional[str]]] = set()

        for row in rows:
            wid = str(row.get("id") or "")
            link = self.WORKSHOPS_URL
            item_key = f"{link}#{wid}" if wid else link

            status = str(row.get("status") or "").lower()
            if status and status not in ("upcoming", "open", "active"):
                ignored_links[item_key] = f"status={status}"
                continue

            date_str = str(row.get("date") or "").strip()[:10]
            dm = re.match(r"^(\d{4})-(\d{2})-(\d{2})$", date_str)
            if not dm:
                ignored_links[item_key] = f"missing/invalid date: {date_str}"
                continue
            ymd = (int(dm.group(1)), int(dm.group(2)), int(dm.group(3)))
            if ymd < today_tuple:
                reason = f"past event - date was {ymd[2]}/{ymd[1]}/{ymd[0]}"
                old_links[item_key] = reason
                ignored_links[item_key] = reason
                continue

            title = str(row.get("title") or "").strip()
            artist_raw = str(row.get("trainer") or "").strip()
            song_clean = _extract_song(title)
            start_t, end_t = _parse_time_from_row(row)
            pricing = _format_pricing(row.get("fee"), str(row.get("description") or ""))
            artist_ids = match_artists(artist_raw, artists_data)

            doc = {
                "payment_link": link,
                "payment_link_type": "url",
                "studio_id": self.config.studio_id,
                "city": self.config.city,
                "uuid": f"{self.config.studio_id}/{wid or date_str}",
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
            if not artist_ids and artist_raw:
                missing_artists.add((link, artist_raw))

        print(f"Fetched {len(workshop_updates)} upcoming workshops (of {len(rows)} active) for {self.config.studio_id}")
        return workshop_updates, ignored_links, old_links, missing_artists
