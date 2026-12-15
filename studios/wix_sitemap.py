"""Wix Events sitemap studio crawler.

Discovers workshop event URLs directly from Wix's `/event-pages-sitemap.xml`
without needing Selenium to crawl paginated listing pages, filtering to recently
updated entries so historical events aren't re-processed every run.

Used by:
- YellowStripe Dance Co. / YSDC (yellowstripedance, Delhi NCR)
- Tarang Studio (taranggstudio, Mumbai)
"""

from datetime import datetime, timedelta
import re
from typing import List, Tuple

import pytz
import requests

from .base_studio import BaseStudio, ScrapeError, StudioConfig


IST = pytz.timezone("Asia/Kolkata")
HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    )
}


class WixSitemapStudio(BaseStudio):
    """Discovers active Wix Event pages from `event-pages-sitemap.xml`."""

    def __init__(
        self,
        sitemap_url: str,
        studio_id: str,
        regex_match_link: str,
        city: str = "bengaluru",
        recent_days: int = 30,
        max_links: int = 25,
        min_fallback_links: int = 3,
    ):
        config = StudioConfig(
            start_url=sitemap_url,
            studio_id=studio_id,
            regex_match_link=regex_match_link,
            max_depth=1,
            max_workers=1,
            city=city,
        )
        super().__init__(config)
        self.recent_days = recent_days
        self.max_links = max_links
        self.min_fallback_links = min_fallback_links

    def scrape_links(self) -> List[str]:
        """Fetch event URLs from the Wix sitemap, filtered to recently modified events."""
        try:
            resp = requests.get(self.config.start_url, headers=HEADERS, timeout=20)
            resp.raise_for_status()
            xml = resp.text
        except Exception as e:
            raise ScrapeError(f"{self.config.studio_id} sitemap fetch failed: {e}") from e

        entries: List[Tuple[str, str]] = []
        for url_block in re.findall(r"<url>(.*?)</url>", xml, re.S):
            loc_m = re.search(r"<loc>\s*([^<]+?)\s*</loc>", url_block)
            if not loc_m:
                continue
            loc = loc_m.group(1).strip()
            if not loc.startswith(self.config.regex_match_link):
                continue
            lm_m = re.search(r"<lastmod>\s*([^<]+?)\s*</lastmod>", url_block)
            lastmod = lm_m.group(1).strip()[:10] if lm_m else ""
            entries.append((loc, lastmod))

        if not entries:
            raise ScrapeError(f"{self.config.studio_id}: 0 matching URLs in {self.config.start_url}")

        # Sort newest lastmod first
        entries.sort(key=lambda pair: pair[1], reverse=True)

        cutoff = (datetime.now(IST).date() - timedelta(days=self.recent_days)).strftime("%Y-%m-%d")
        recent = [loc for loc, lm in entries if lm and lm >= cutoff]

        if recent:
            selected = recent[: self.max_links]
        else:
            # Sitemap is valid, just no recent edits — check the latest few so pipeline
            # cleanly validates them instead of treating an empty list as a broken scrape.
            selected = [loc for loc, _ in entries[: self.min_fallback_links]]

        print(
            f"Found {len(selected)} recent workshop links (of {len(entries)} total) "
            f"for {self.config.studio_id}"
        )
        return selected
