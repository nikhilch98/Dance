"""All Things Studio (allthingsstudio) direct Wix Store JSON scraper — Mumbai.

Discovers active workshop product pages from:
  https://www.allthingsstudio.com/store-products-sitemap.xml

Each product page embeds a clean `ats-class` JSON object inside
`<script type="application/json" id="wix-warmup-data">` with exact:
  pid, title (artist), song, date (YYYY-MM-DD), start (HH:MM), end (HH:MM),
  price, sale, saleLabel, earlyEnd, soldOut, desc.

Zero Selenium/Playwright or AI extraction required.
"""

from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime
import json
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
    ),
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9",
}


def _find_ats_class(node: Any) -> Optional[Dict[str, Any]]:
    """Recursively locate the `ats-class` dict inside Wix warmup JSON."""
    if isinstance(node, dict):
        if "ats-class" in node and isinstance(node["ats-class"], dict):
            return node["ats-class"]
        for v in node.values():
            res = _find_ats_class(v)
            if res is not None:
                return res
    elif isinstance(node, list):
        for item in node:
            res = _find_ats_class(item)
            if res is not None:
                return res
    return None


def _to_12h(raw: Optional[str]) -> Optional[str]:
    """Convert '17:30' -> '05:30 PM'."""
    if not raw:
        return None
    m = re.match(r"^\s*(\d{1,2}):(\d{2})(?::\d{2})?\s*$", str(raw))
    if not m:
        return None
    hh, mm = int(m.group(1)), int(m.group(2))
    ampm = "AM" if hh < 12 else "PM"
    hh12 = hh % 12 or 12
    return f"{hh12:02d}:{mm:02d} {ampm}"


def _format_pricing(ats: Dict[str, Any]) -> Optional[str]:
    """Format tiered pricing from `sale`, `saleLabel`, `earlyEnd`, and `price`."""
    now_ms = int(time.time() * 1000)
    price = ats.get("price")
    sale = ats.get("sale")
    sale_label = (ats.get("saleLabel") or "Early Bird").strip()
    early_end = ats.get("earlyEnd")

    lines: List[str] = []
    sale_active = sale is not None and (not early_end or int(early_end) > now_ms)
    if sale is not None:
        try:
            s_amt = int(round(float(sale)))
            if s_amt > 0:
                lbl = f"Early Bird ({sale_label})" if "early" not in sale_label.lower() else sale_label
                if sale_active or price is None or float(sale) < float(price):
                    lines.append(f"₹{s_amt} ({lbl})")
        except (TypeError, ValueError):
            pass

    if price is not None:
        try:
            p_amt = int(round(float(price)))
            if p_amt > 0:
                if lines:
                    lines.append(f"₹{p_amt} (Regular)")
                else:
                    lines.append(f"₹{p_amt}")
        except (TypeError, ValueError):
            pass

    return "\n".join(lines) if lines else None


class AllThingsStudio(BaseStudio):
    """Direct Wix Store warmup-JSON scraper for All Things Studio (Andheri West, Mumbai)."""

    SITEMAP_URL = "https://www.allthingsstudio.com/store-products-sitemap.xml"
    BASE_URL = "https://www.allthingsstudio.com"

    def __init__(
        self,
        studio_id: str = "allthingsstudio",
        city: str = "mumbai",
        max_workers: int = 6,
    ):
        config = StudioConfig(
            start_url=self.SITEMAP_URL,
            studio_id=studio_id,
            regex_match_link="https://www.allthingsstudio.com/product-page/",
            max_depth=1,
            max_workers=max_workers,
            city=city,
        )
        super().__init__(config)

    def scrape_links(self) -> List[str]:
        resp = requests.get(self.SITEMAP_URL, headers=HEADERS, timeout=20)
        resp.raise_for_status()
        urls = [
            u.strip()
            for u in re.findall(r"<loc>\s*([^<]+?)\s*</loc>", resp.text)
            if u.strip().startswith(self.config.regex_match_link)
        ]
        return list(dict.fromkeys(urls))

    def _fetch_product(self, url: str) -> Tuple[str, Optional[Dict[str, Any]], Optional[str]]:
        try:
            resp = requests.get(url, headers=HEADERS, timeout=20)
            resp.raise_for_status()
            m = re.search(
                r'<script type="application/json" id="wix-warmup-data">(.*?)</script>',
                resp.text,
                re.S,
            )
            if not m:
                return url, None, "error: wix-warmup-data missing"
            data = json.loads(m.group(1))
            ats = _find_ats_class(data)
            if not ats:
                return url, None, "no ats-class workshop payload"
            return url, ats, None
        except Exception as e:
            return url, None, f"error: fetch failed: {e}"

    def fetch_structured_workshops(
        self, artists_data: List[Dict[str, Any]], version: int = 1
    ) -> Tuple[List[Dict[str, Any]], Dict[str, str], Dict[str, str], Set[Tuple[str, Optional[str]]]]:
        """Fetch all active upcoming workshops from All Things Studio product pages."""
        try:
            product_urls = self.scrape_links()
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id} sitemap fetch failed: {e}") from e

        if not product_urls:
            raise ScrapeError(f"{self.config.studio_id}: 0 product URLs in sitemap")

        now_ist = datetime.now(IST)
        today_tuple = (now_ist.year, now_ist.month, now_ist.day)

        workshop_updates: List[Dict[str, Any]] = []
        ignored_links: Dict[str, str] = {}
        old_links: Dict[str, str] = {}
        missing_artists: Set[Tuple[str, Optional[str]]] = set()

        with ThreadPoolExecutor(max_workers=self.config.max_workers) as pool:
            futures = [pool.submit(self._fetch_product, u) for u in product_urls]
            for fut in as_completed(futures):
                url, ats, err = fut.result()
                if err or not ats:
                    ignored_links[url] = err or "empty payload"
                    continue

                if ats.get("soldOut"):
                    ignored_links[url] = "sold out"
                    continue

                date_str = str(ats.get("date") or "").strip()[:10]
                dm = re.match(r"^(\d{4})-(\d{2})-(\d{2})$", date_str)
                if not dm:
                    ignored_links[url] = f"missing/invalid date: {date_str}"
                    continue

                ymd = (int(dm.group(1)), int(dm.group(2)), int(dm.group(3)))
                if ymd < today_tuple:
                    reason = f"past event - date was {ymd[2]}/{ymd[1]}/{ymd[0]}"
                    old_links[url] = reason
                    ignored_links[url] = reason
                    continue

                start_t = _to_12h(ats.get("start"))
                end_t = _to_12h(ats.get("end"))
                if not start_t:
                    ignored_links[url] = f"missing start time: {ats.get('start')}"
                    continue

                artist_raw = str(ats.get("title") or "").strip()
                song_raw = str(ats.get("song") or "").strip()
                if not song_raw:
                    # Try parsing "Song: ..." from HTML description
                    sm = re.search(r"Song\s*:\s*([^<\n]{2,80})", str(ats.get("desc") or ""), re.I)
                    song_raw = sm.group(1).strip() if sm else ""

                # Skip non-dance wellness/flexibility sessions (e.g. yoga, splits, pilates, breathwork)
                non_dance_blob = f"{song_raw} {artist_raw} {ats.get('desc') or ''}"
                if re.search(
                    r"\b(?:yoga|pilates|splits?|stretch(?:ing)?|flexibility|mobility|meditation|breathwork|sound\s*healing|inner\s*thighs?)\b",
                    non_dance_blob,
                    re.I,
                ):
                    ignored_links[url] = f"non-dance wellness/fitness session ({song_raw or artist_raw})"
                    continue

                artist_ids = match_artists(artist_raw, artists_data)
                pricing = _format_pricing(ats)
                pid = str(ats.get("pid") or url.rstrip("/").split("/")[-1])

                doc = {
                    "payment_link": url,
                    "payment_link_type": "url",
                    "studio_id": self.config.studio_id,
                    "city": self.config.city,
                    "uuid": f"{self.config.studio_id}/{pid}",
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
                    "song": song_raw.lower() if song_raw else None,
                    "pricing_info": pricing,
                    "artist_id_list": artist_ids,
                    "updated_at": time.time(),
                    "version": version,
                    "choreo_insta_link": None,
                    "is_archived": False,
                }
                workshop_updates.append(doc)
                if not artist_ids and artist_raw:
                    missing_artists.add((url, artist_raw))

        print(f"Fetched {len(workshop_updates)} upcoming workshops (of {len(product_urls)} products) for {self.config.studio_id}")
        return workshop_updates, ignored_links, old_links, missing_artists
