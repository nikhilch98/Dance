"""Tangerine Arts Studio (tangerineartsstudio) direct schedule scraper — Mumbai.

Fetches upcoming dance workshops directly from Tangerine's schedule AJAX endpoint:
  POST https://www.tangerineartsstudio.com/welcome/get_schedule_data_by_date
  body: ddate=YYYY-MM-DD&page=schedule

Each day's HTML contains both summary cards (.shadule-chart) and full Bootstrap
modals (#exampleModal<class_id>) with song, choreographer, date, time, and price.
"""

from datetime import datetime, timedelta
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
    )
}


def _normalize_time_12h(raw: str) -> Optional[str]:
    """Normalize time strings like '11:00 AM' or '5:30 pm' into 'HH:MM AM/PM'."""
    if not raw:
        return None
    m = re.match(r"^\s*(\d{1,2})(?::(\d{2}))?\s*(AM|PM)\s*$", raw.strip(), re.IGNORECASE)
    if not m:
        return None
    hh = int(m.group(1))
    mm = int(m.group(2) or "0")
    ampm = m.group(3).upper()
    return f"{hh:02d}:{mm:02d} {ampm}"


def _parse_time_range(raw: str) -> Tuple[Optional[str], Optional[str]]:
    """Parse '11:00 AM - 01:00 PM' or '11:00 AM to 01:00 PM' into (start, end)."""
    if not raw:
        return None, None
    parts = re.split(r"\s*(?:-|–|—|\bto\b)\s*", raw.strip(), maxsplit=1, flags=re.IGNORECASE)
    start_t = _normalize_time_12h(parts[0]) if parts else None
    end_t = _normalize_time_12h(parts[1]) if len(parts) > 1 else None
    return start_t, end_t


def _extract_artist_from_title_or_by(title: str, by_field: str) -> str:
    """Prefer duo/full artist names from title ('... with Vivek X Aakansha'), else 'By'."""
    t = (title or "").strip()
    by = (by_field or "").strip()
    m = re.search(r"\b(?:with|by)\s+(.+)$", t, re.IGNORECASE)
    if m:
        from_title = re.sub(r"\s+", " ", m.group(1)).strip(" -|–—")
        if from_title:
            # If title has a collab (X / & / and) or 'By' is empty, use title's artist(s)
            if re.search(r"\b(?:x|&|and)\b", from_title, re.IGNORECASE) or not by:
                return from_title
            # If 'By' is a fuller version of the same first name, prefer 'By'
            if by.lower().startswith(from_title.lower().split()[0]):
                return by
            return from_title
    return by


def _clean_price(raw: str) -> Optional[str]:
    """Normalize '₹ 950' -> '₹950'."""
    if not raw:
        return None
    m = re.search(r"(?:₹|Rs\.?|INR)\s*([0-9,]+(?:\.[0-9]+)?)", raw, re.IGNORECASE)
    if m:
        amt = m.group(1).replace(",", "")
        try:
            n = int(round(float(amt)))
            return f"₹{n}" if n > 0 else None
        except ValueError:
            return f"₹{amt}"
    return raw.strip() or None


class TangerineStudio(BaseStudio):
    """Direct HTTP scraper for Tangerine Arts Studio (Bandra West, Mumbai)."""

    SCHEDULE_URL = "https://www.tangerineartsstudio.com/schedule"
    API_URL = "https://www.tangerineartsstudio.com/welcome/get_schedule_data_by_date"

    def __init__(
        self,
        studio_id: str = "tangerineartsstudio",
        city: str = "mumbai",
        days_ahead: int = 30,
    ):
        config = StudioConfig(
            start_url=self.SCHEDULE_URL,
            studio_id=studio_id,
            regex_match_link=self.SCHEDULE_URL,
            max_depth=1,
            max_workers=1,
            city=city,
        )
        super().__init__(config)
        self.days_ahead = days_ahead

    def scrape_links(self) -> List[str]:
        return [self.SCHEDULE_URL]

    def fetch_structured_workshops(
        self, artists_data: List[Dict[str, Any]], version: int = 1
    ) -> Tuple[List[Dict[str, Any]], Dict[str, str], Dict[str, str], Set[Tuple[str, Optional[str]]]]:
        """Fetch upcoming DANCE workshops across the next `days_ahead` days."""
        now_ist = datetime.now(IST)
        today_date = now_ist.date()

        session = requests.Session()
        session.headers.update(HEADERS)

        workshop_updates: List[Dict[str, Any]] = []
        ignored_links: Dict[str, str] = {}
        old_links: Dict[str, str] = {}
        missing_artists: Set[Tuple[str, Optional[str]]] = set()
        seen_keys: Set[Tuple[str, str, str]] = set()

        successful_days = 0
        consecutive_errors = 0

        for offset in range(self.days_ahead):
            target_date = today_date + timedelta(days=offset)
            ddate = target_date.strftime("%Y-%m-%d")
            try:
                resp = session.post(
                    self.API_URL,
                    data={"ddate": ddate, "page": "schedule"},
                    timeout=15,
                )
                resp.raise_for_status()
                html = resp.text
                successful_days += 1
                consecutive_errors = 0
            except Exception as e:
                consecutive_errors += 1
                ignored_links[f"{self.SCHEDULE_URL}?date={ddate}"] = f"error: fetch failed: {e}"
                if consecutive_errors >= 5:
                    raise ScrapeError(
                        f"{self.config.studio_id}: 5 consecutive schedule fetch failures (last: {e})"
                    ) from e
                continue

            if not html or "No schedule found" in html:
                continue

            soup = BeautifulSoup(html, "html.parser")
            for card in soup.select(".shadule-chart"):
                heading_el = card.select_one(".headingchart")
                category = heading_el.get_text(" ", strip=True).upper() if heading_el else ""
                if category != "DANCE":
                    continue

                book_a = card.select_one("a[data-bs-target]")
                modal_target = (book_a.get("data-bs-target") or "").lstrip("#") if book_a else ""
                modal = soup.find(id=modal_target) if modal_target else None

                # Fallback card fields
                card_time = (
                    card.select_one(".time-section").get_text(" ", strip=True)
                    if card.select_one(".time-section")
                    else ""
                )
                card_song = (
                    card.select_one(".techer-name").get_text(" ", strip=True)
                    if card.select_one(".techer-name")
                    else ""
                )
                card_title = (
                    card.select_one(".main-heading-chart").get_text(" ", strip=True)
                    if card.select_one(".main-heading-chart")
                    else ""
                )

                # Extract structured detail rows from modal when present
                details: Dict[str, str] = {}
                modal_title = card_title
                class_id = re.sub(r"\D+", "", modal_target) or f"{ddate}-{len(workshop_updates)}"
                if modal:
                    mt = modal.select_one(".course-modal-title")
                    if mt:
                        modal_title = mt.get_text(" ", strip=True)
                    for item in modal.select(".course-detail-item"):
                        lbl_el = item.select_one(".course-detail-label")
                        val_el = item.select_one(".course-detail-value")
                        if lbl_el and val_el:
                            details[lbl_el.get_text(" ", strip=True).lower()] = val_el.get_text(" ", strip=True)
                    cid_input = modal.select_one('input[name="class_id"]')
                    if cid_input and cid_input.get("value"):
                        class_id = cid_input["value"].strip()

                # Parse date (prefer modal Date, else target_date)
                ymd = (target_date.year, target_date.month, target_date.day)
                if details.get("date"):
                    dm = re.match(r"^(\d{4})-(\d{2})-(\d{2})$", details["date"].strip())
                    if dm:
                        ymd = (int(dm.group(1)), int(dm.group(2)), int(dm.group(3)))

                if ymd < (today_date.year, today_date.month, today_date.day):
                    continue

                time_raw = details.get("time") or card_time
                start_t, end_t = _parse_time_range(time_raw)
                if not start_t:
                    ignored_links[f"{self.SCHEDULE_URL}#class-{class_id}"] = f"missing start_time ({time_raw})"
                    continue

                # Skip recurring weekly regulars/classes (keep workshops, choreo sessions, intensives)
                title_lower = (modal_title or "").lower()
                if re.search(r"\bregulars?\b", title_lower) or (
                    not details.get("song")
                    and not card_song
                    and not re.search(r"\b(?:workshop|choreo(?:graphy)?|intensive|bootcamp|masterclass)\b", title_lower)
                ):
                    ignored_links[f"{self.SCHEDULE_URL}#class-{class_id}-{ddate}"] = f"recurring regular class ({modal_title})"
                    continue

                song_raw = details.get("song") or card_song
                if not song_raw:
                    # Try extracting song from title before "Choreography Workshop"
                    sm = re.match(r"^(.+?)\s+(?:choreo(?:graphy)?\s+)?workshop\b", modal_title, re.IGNORECASE)
                    song_raw = sm.group(1).strip() if sm else modal_title
                song_clean = re.sub(r"\s+", " ", (song_raw or "")).strip()

                artist_raw = _extract_artist_from_title_or_by(modal_title, details.get("by", ""))
                artist_ids = match_artists(artist_raw, artists_data)
                pricing = _clean_price(details.get("price", ""))

                dedup_key = (str(class_id), f"{ymd[0]}-{ymd[1]:02d}-{ymd[2]:02d}", start_t)
                if dedup_key in seen_keys:
                    continue
                seen_keys.add(dedup_key)

                link = self.SCHEDULE_URL
                doc = {
                    "payment_link": link,
                    "payment_link_type": "url",
                    "studio_id": self.config.studio_id,
                    "city": self.config.city,
                    "uuid": f"{self.config.studio_id}/{class_id}/{ymd[0]}{ymd[1]:02d}{ymd[2]:02d}",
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

        if successful_days == 0:
            raise ScrapeError(f"{self.config.studio_id}: failed to fetch any schedule days")

        print(f"Fetched {len(workshop_updates)} upcoming DANCE workshops for {self.config.studio_id}")
        return workshop_updates, ignored_links, old_links, missing_artists
