"""10 Ft. Down Studios (10ftdown.studios) Linktree -> Exly workshop scraper — Delhi NCR.

Reads the official studio Linktree (https://linktr.ee/10ftdown.studios) `__NEXT_DATA__`
JSON, resolves each active Exly link (https://10ftdownstudio.exlyapp.com/plan/<uuid>),
and parses Exly's `__NEXT_DATA__` event payload (sessions, ISO timestamps, tiers, song, artist).
"""

from datetime import datetime
import json
import re
import time
from typing import Any, Dict, List, Optional, Set, Tuple

from bs4 import BeautifulSoup
import pytz
import requests

from .base_studio import BaseStudio, ScrapeError, StudioConfig
from .rtribe import match_artists


IST = pytz.timezone("Asia/Kolkata")
HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    ),
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9",
    "Upgrade-Insecure-Requests": "1",
}


def _fetch_linktree_html(session: requests.Session, url: str) -> str:
    """Fetch Linktree HTML via requests with browser headers, falling back to Selenium on 403/406."""
    resp = session.get(url, timeout=20)
    if resp.status_code in (403, 406):
        from utils.utils import fetch_url_with_selenium
        _, html = fetch_url_with_selenium(url, timeout=30)
        if not html:
            resp.raise_for_status()
        return html
    resp.raise_for_status()
    return resp.text


def _extract_next_data(html: str) -> Optional[Dict[str, Any]]:
    m = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    if not m:
        return None
    try:
        return json.loads(m.group(1))
    except Exception:
        return None


def _parse_iso_ist(raw: Optional[str]) -> Optional[datetime]:
    if not raw:
        return None
    s = str(raw).strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(s)
    except ValueError:
        return None
    if dt.tzinfo is None:
        return IST.localize(dt)
    return dt.astimezone(IST)


def _extract_song_and_artist(title: str, desc_text: str) -> Tuple[str, str]:
    """Parse song and choreographer from titles like:
    'Delhi | First 10 Spots | I Hate Love Storys workshop by Dharmik I 7th March(Sat) 5-7 PM'
    """
    cleaned = re.sub(r"\s+", " ", (title or "")).strip()
    # Strip leading city / spot-tier tags separated by '|'
    parts = [p.strip() for p in re.split(r"\s*\|\s*", cleaned) if p.strip()]
    core = ""
    for p in parts:
        if re.match(r"^(?:delhi|gurgaon|gurugram|ncr|noida|first\s+\d+|post\s+\d+|early\s*bird|ots)", p, re.I):
            continue
        core = p
        break
    if not core:
        core = cleaned

    # Strip trailing date segment separated by ' I ' (capital I used as pipe)
    core = re.split(r"\s+I\s+\d{1,2}(?:st|nd|rd|th)?\b", core, maxsplit=1)[0].strip()

    song = ""
    artist = ""
    m = re.search(
        r"^(.+?)\s+(?:choreo(?:graphy)?\s+)?workshops?\s+(?:by|with)\s+(.+)$",
        core,
        re.IGNORECASE,
    )
    if m:
        song = m.group(1).strip(" -|–—")
        artist = m.group(2).strip(" -|–—")
    else:
        m2 = re.search(r"^(.+?)\s+(?:by|with)\s+(.+)$", core, re.IGNORECASE)
        if m2:
            song = m2.group(1).strip(" -|–—")
            artist = m2.group(2).strip(" -|–—")
        else:
            # e.g. "Nanak Singh Choreo Workshops" -> artist only
            m3 = re.search(r"^(.+?)\s+(?:choreo(?:graphy)?\s+)?workshops?$", core, re.IGNORECASE)
            artist = m3.group(1).strip() if m3 else core

    # Check description for explicit 🎵 song line when song is empty
    if not song and desc_text:
        sm = re.search(r"🎵\s*([^\n|]{2,70})", desc_text)
        if sm:
            song = sm.group(1).strip()

    # Clean trailing date fragments from artist
    artist = re.split(r"\s+\d{1,2}(?:st|nd|rd|th)?\s+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)", artist, maxsplit=1, flags=re.I)[0].strip(" -|I")
    return song, artist


def _extract_pricing(desc_text: str, short_desc: str) -> Optional[str]:
    """Extract tiered pricing lines (First 10 / Post 10 / OTS) from Exly description."""
    tiers: List[str] = []
    if desc_text:
        for line in desc_text.splitlines():
            line = re.sub(r"\s+", " ", line).strip()
            if not line:
                continue
            if re.search(r"₹\s*[0-9,]+", line) and re.search(
                r"(first|early|post|regular|standard|ots|on\s+the\s+spot|combo|both|single|phase)",
                line,
                re.I,
            ):
                if re.search(r"first\s+\d+", line, re.I) and "early" not in line.lower():
                    line = f"Early Bird ({line})"
                tiers.append(line)
    if tiers:
        return "\n".join(tiers[:6])
    if short_desc:
        m = re.search(r"₹\s*([0-9,]+)", short_desc)
        if m:
            return f"₹{m.group(1).replace(',', '')}"
    return None


def _collect_sessions(event_obj: Dict[str, Any]) -> List[Tuple[datetime, Optional[datetime]]]:
    """Recursively locate ISO start_time/end_time session pairs in an Exly event dict."""
    results: List[Tuple[datetime, Optional[datetime]]] = []

    def walk(node: Any) -> None:
        if isinstance(node, dict):
            if "start_time" in node and isinstance(node["start_time"], str) and "T" in node["start_time"]:
                st = _parse_iso_ist(node.get("start_time"))
                en = _parse_iso_ist(node.get("end_time"))
                if st:
                    results.append((st, en))
            for v in node.values():
                walk(v)
        elif isinstance(node, list):
            for item in node:
                walk(item)

    walk(event_obj)
    # Deduplicate by start timestamp
    seen: Set[str] = set()
    unique: List[Tuple[datetime, Optional[datetime]]] = []
    for st, en in results:
        k = st.isoformat()
        if k not in seen:
            seen.add(k)
            unique.append((st, en))
    return unique


class TenFtDownStudio(BaseStudio):
    """Direct Linktree + Exly scraper for 10 Ft. Down Studios (CR Park, Delhi & Gurugram)."""

    LINKTREE_URL = "https://linktr.ee/10ftdown.studios"

    def __init__(self, studio_id: str = "10ftdown.studios", city: str = "delhi-ncr"):
        config = StudioConfig(
            start_url=self.LINKTREE_URL,
            studio_id=studio_id,
            regex_match_link="https://exly",
            max_depth=1,
            max_workers=1,
            city=city,
        )
        super().__init__(config)

    def scrape_links(self) -> List[str]:
        resp = requests.get(self.LINKTREE_URL, headers=HEADERS, timeout=20)
        resp.raise_for_status()
        nd = _extract_next_data(resp.text) or {}
        links = nd.get("props", {}).get("pageProps", {}).get("links", [])
        return [l["url"] for l in links if l.get("url") and "exly" in l["url"].lower()]

    def fetch_structured_workshops(
        self, artists_data: List[Dict[str, Any]], version: int = 1
    ) -> Tuple[List[Dict[str, Any]], Dict[str, str], Dict[str, str], Set[Tuple[str, Optional[str]]]]:
        """Fetch active Exly workshop listings from 10 Ft. Down's official Linktree."""
        session = requests.Session()
        session.headers.update(HEADERS)

        try:
            lt_html = _fetch_linktree_html(session, self.LINKTREE_URL)
            lt_nd = _extract_next_data(lt_html)
            if not lt_nd:
                raise ValueError("Linktree __NEXT_DATA__ not found")
            lt_links = lt_nd.get("props", {}).get("pageProps", {}).get("links", [])
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id} Linktree fetch failed: {e}") from e

        now_ist = datetime.now(IST)
        today_tuple = (now_ist.year, now_ist.month, now_ist.day)

        workshop_updates: List[Dict[str, Any]] = []
        ignored_links: Dict[str, str] = {}
        old_links: Dict[str, str] = {}
        missing_artists: Set[Tuple[str, Optional[str]]] = set()

        for entry in lt_links:
            raw_url = (entry.get("url") or "").strip()
            lt_title = (entry.get("title") or "").strip()
            if not raw_url or "exly" not in raw_url.lower():
                continue

            try:
                ex_resp = session.get(raw_url, timeout=20, allow_redirects=True)
                ex_resp.raise_for_status()
                final_url = ex_resp.url
                ex_nd = _extract_next_data(ex_resp.text)
                if not ex_nd:
                    ignored_links[raw_url] = "error: Exly __NEXT_DATA__ missing"
                    continue
            except Exception as e:
                ignored_links[raw_url] = f"error: Exly fetch failed: {e}"
                continue

            init_state = ex_nd.get("props", {}).get("initialState", {})
            ev_state = init_state.get("event", {})
            selected_id = ev_state.get("selectedEvent")
            ev_list = ev_state.get("list", {})
            ev_obj = ev_list.get(selected_id) if isinstance(ev_list, dict) and selected_id else None
            if not isinstance(ev_obj, dict):
                # Fallback to first event dict in list
                if isinstance(ev_list, dict) and ev_list:
                    ev_obj = next(iter(ev_list.values()))
                else:
                    ignored_links[final_url] = "no Exly event payload"
                    continue

            desc_html = ev_obj.get("description") or ""
            desc_text = BeautifulSoup(desc_html, "html.parser").get_text("\n", strip=True)
            title = ev_obj.get("title") or lt_title
            short_desc = ev_obj.get("short_description") or ""

            sessions = _collect_sessions(ev_obj)
            if not sessions:
                ignored_links[final_url] = "no session timestamps in Exly payload"
                continue

            song_clean, artist_raw = _extract_song_and_artist(title, desc_text)
            pricing = _extract_pricing(desc_text, short_desc)
            artist_ids = match_artists(artist_raw, artists_data)

            upcoming_td = []
            latest_past: Optional[Tuple[int, int, int]] = None
            for st_dt, en_dt in sessions:
                ymd = (st_dt.year, st_dt.month, st_dt.day)
                if ymd < today_tuple:
                    latest_past = ymd
                    continue
                upcoming_td.append(
                    {
                        "day": st_dt.day,
                        "month": st_dt.month,
                        "year": st_dt.year,
                        "start_time": st_dt.strftime("%I:%M %p"),
                        "end_time": en_dt.strftime("%I:%M %p") if en_dt else None,
                    }
                )

            if not upcoming_td:
                if latest_past:
                    reason = f"past event - date was {latest_past[2]}/{latest_past[1]}/{latest_past[0]}"
                else:
                    reason = "no upcoming sessions"
                old_links[final_url] = reason
                ignored_links[final_url] = reason
                continue

            plan_id = str(selected_id or ev_obj.get("id") or final_url.rstrip("/").split("/")[-1])
            doc = {
                "payment_link": final_url,
                "payment_link_type": "url",
                "studio_id": self.config.studio_id,
                "city": self.config.city,
                "uuid": f"{self.config.studio_id}/{plan_id}",
                "event_type": "workshop",
                "time_details": upcoming_td,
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
                missing_artists.add((final_url, artist_raw))

        print(f"Fetched {len(workshop_updates)} upcoming workshops for {self.config.studio_id}")
        return workshop_updates, ignored_links, old_links, missing_artists
