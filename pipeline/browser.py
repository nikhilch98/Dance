"""Single-browser concurrent Playwright fetcher + lightweight HTTP scraper for Pipeline v2.

Reuses ONE headless Chrome process across an entire refresh run and fetches up
to `concurrency` workshop pages concurrently across tabs via `playwright.async_api`
— cutting multi-page fetch latency ~3-4x without spawning extra Chrome processes.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass, field
from datetime import datetime, timedelta
import hashlib
import os
import re
import time
from typing import Dict, List, Optional, Tuple
from urllib.parse import urljoin

import requests

from pipeline.models import IST, StudioSpec


CHROME_CANDIDATES = [
    os.environ.get("NACHNA_CHROME_PATH"),
    "/usr/bin/google-chrome",
    "/usr/bin/google-chrome-stable",
    "/usr/bin/chromium",
    "/usr/bin/chromium-browser",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
]

BLOCKED_ANALYTICS_HOSTS = (
    "google-analytics.com",
    "googletagmanager.com",
    "connect.facebook.net",
    "doubleclick.net",
    "frog.wix.com",
)


def find_system_chrome() -> Optional[str]:
    return next((p for p in CHROME_CANDIDATES if p and os.path.isfile(p) and os.access(p, os.X_OK)), None)


class ScrapeError(Exception):
    """Raised when a studio listing couldn't be scraped cleanly."""


@dataclass
class PagePayload:
    url: str
    title: str
    text: str
    json_ld: List[str] = field(default_factory=list)
    instagram_urls: List[str] = field(default_factory=list)
    content_hash: str = ""
    fetch_ms: int = 0
    screenshot_path: Optional[str] = None

    @property
    def is_sparse_text(self) -> bool:
        return len(self.text.strip()) < 180


def compute_content_hash(title: str, text: str, json_ld: List[str]) -> str:
    norm = re.sub(r"\s+", " ", f"{title}\n{text}\n{' '.join(json_ld)}").strip()
    return hashlib.sha256(norm.encode("utf-8", errors="ignore")).hexdigest()[:24]


class BrowserSession:
    """Shared headless Chrome session (async Playwright under a clean sync facade)."""

    def __init__(self, page_timeout_ms: int = 35000):
        self.page_timeout_ms = page_timeout_ms
        self._http = requests.Session()
        self._http.headers.update(
            {
                "User-Agent": (
                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
                )
            }
        )
        self._loop = asyncio.new_event_loop()
        self._pw = None
        self._browser = None
        self._context = None

    def __enter__(self) -> "BrowserSession":
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        self.close()

    async def _ensure_browser_async(self):
        if self._context is not None:
            return
        from playwright.async_api import async_playwright

        self._pw = await async_playwright().start()
        chrome = find_system_chrome()
        launch_kwargs = {
            "headless": True,
            "args": [
                "--no-sandbox",
                "--disable-dev-shm-usage",
                "--disable-gpu",
                "--disable-blink-features=AutomationControlled",
            ],
        }
        if chrome:
            launch_kwargs["executable_path"] = chrome
        self._browser = await self._pw.chromium.launch(**launch_kwargs)
        self._context = await self._browser.new_context(
            viewport={"width": 1440, "height": 900},
            user_agent=self._http.headers["User-Agent"],
        )

    async def _close_async(self) -> None:
        for obj, method in ((self._context, "close"), (self._browser, "close"), (self._pw, "stop")):
            if obj is not None:
                try:
                    await getattr(obj, method)()
                except Exception:
                    pass
        self._context = None
        self._browser = None
        self._pw = None

    def close(self) -> None:
        try:
            self._loop.run_until_complete(self._close_async())
        except Exception:
            pass
        try:
            self._loop.close()
        except Exception:
            pass
        try:
            self._http.close()
        except Exception:
            pass

    async def _route_filter(self, route) -> None:
        req = route.request
        if req.resource_type in ("media", "font") or any(h in req.url for h in BLOCKED_ANALYTICS_HOSTS):
            await route.abort()
        else:
            await route.continue_()

    async def _render_html_async(
        self, url: str, wait_for_regex: Optional[str] = None, wait_ms: int = 1600
    ) -> Tuple[str, str]:
        await self._ensure_browser_async()
        page = await self._context.new_page()
        page.set_default_timeout(self.page_timeout_ms)
        try:
            await page.route("**/*", self._route_filter)
            await page.goto(url, wait_until="domcontentloaded", timeout=self.page_timeout_ms)
            try:
                await page.wait_for_load_state("networkidle", timeout=6000)
            except Exception:
                pass

            if wait_for_regex:
                deadline = time.time() + 18
                rx = re.compile(wait_for_regex)
                while time.time() < deadline:
                    if rx.search(await page.content()):
                        break
                    await page.wait_for_timeout(350)
            else:
                await page.wait_for_timeout(wait_ms)

            return page.url, await page.content()
        finally:
            try:
                await page.close()
            except Exception:
                pass

    def scrape_studio_links(self, studio: StudioSpec) -> List[str]:
        """Fetch a studio's listing page (or sitemap XML) and return deduplicated workshop URLs."""
        if studio.fetch_mode == "sitemap_xml":
            try:
                resp = self._http.get(studio.start_url, timeout=25)
                resp.raise_for_status()
                xml = resp.text
            except Exception as e:
                raise ScrapeError(f"{studio.id}: failed fetching sitemap {studio.start_url}: {e}") from e

            rx = re.compile(studio.link_regex)
            entries: List[Tuple[str, str]] = []
            seen_loc = set()
            for url_block in re.findall(r"<url>(.*?)</url>", xml, re.S):
                loc_m = re.search(r"<loc>\s*([^<]+?)\s*</loc>", url_block)
                if not loc_m:
                    continue
                loc = loc_m.group(1).strip()
                if not rx.search(loc):
                    continue
                key = loc.lower()
                if key in seen_loc:
                    continue
                seen_loc.add(key)
                lm_m = re.search(r"<lastmod>\s*([^<]+?)\s*</lastmod>", url_block)
                lastmod = lm_m.group(1).strip()[:10] if lm_m else ""
                entries.append((loc, lastmod))

            if not entries:
                raise ScrapeError(f"{studio.id}: 0 matching URLs in {studio.start_url}")

            entries.sort(key=lambda pair: pair[1], reverse=True)
            cutoff = (datetime.now(IST).date() - timedelta(days=studio.sitemap_recent_days)).strftime("%Y-%m-%d")
            recent = [loc for loc, lm in entries if lm and lm >= cutoff]
            if recent:
                return recent[: studio.sitemap_max_links]
            return [loc for loc, _ in entries[: studio.sitemap_min_fallback_links]]

        try:
            if studio.fetch_mode == "http":
                resp = self._http.get(studio.start_url, timeout=25)
                resp.raise_for_status()
                final_url, html = resp.url, resp.text
            else:
                final_url, html = self._loop.run_until_complete(
                    self._render_html_async(studio.start_url, wait_for_regex=studio.wait_for_regex)
                )
        except Exception as e:
            raise ScrapeError(f"{studio.id}: failed fetching {studio.start_url}: {e}") from e

        if not html:
            raise ScrapeError(f"{studio.id}: empty HTML from {studio.start_url}")

        matches = re.findall(studio.link_regex, html)
        links = []
        seen = set()
        for raw in matches:
            link = raw.strip()
            if studio.link_prefix and link.startswith("/"):
                link = studio.link_prefix.rstrip("/") + link
            elif link.startswith("/"):
                link = urljoin(final_url, link)
            link = link.split("&quot;")[0].rstrip(".,;)")
            norm_key = link.lower()
            if norm_key not in seen:
                seen.add(norm_key)
                links.append(link)

        if not links:
            raise ScrapeError(f"{studio.id}: 0 links matched {studio.link_regex!r}")
        return links

    async def _fetch_one_page_async(
        self, url: str, screenshot_path: Optional[str], sem: asyncio.Semaphore
    ) -> Tuple[str, Optional[PagePayload], Optional[str]]:
        async with sem:
            t0 = time.time()
            await self._ensure_browser_async()
            page = await self._context.new_page()
            page.set_default_timeout(self.page_timeout_ms)
            try:
                await page.route("**/*", self._route_filter)
                await page.goto(url, wait_until="domcontentloaded", timeout=self.page_timeout_ms)
                try:
                    await page.wait_for_load_state("networkidle", timeout=4000)
                except Exception:
                    pass
                await page.wait_for_timeout(800)

                try:
                    await page.evaluate(
                        """() => {
                            for (const el of document.querySelectorAll('button, a')) {
                                const txt = (el.innerText || '').trim().toLowerCase();
                                if (txt === 'read more' || txt === 'show more' || txt === 'see more') {
                                    el.click();
                                }
                            }
                        }"""
                    )
                    await page.wait_for_timeout(250)
                except Exception:
                    pass

                extracted = await page.evaluate(
                    """() => {
                        const title = document.title || '';
                        const text = (document.body && document.body.innerText) ? document.body.innerText : '';
                        const jsonLd = Array.from(document.querySelectorAll('script[type="application/ld+json"]'))
                            .map(s => (s.textContent || '').trim())
                            .filter(Boolean);
                        const igLinks = Array.from(document.querySelectorAll('a[href*="instagram.com"]'))
                            .map(a => a.href)
                            .filter(Boolean);
                        return { title, text, jsonLd, igLinks };
                    }"""
                )

                title = (extracted.get("title") or "").strip()
                text = (extracted.get("text") or "").strip()
                json_ld = extracted.get("jsonLd") or []
                ig_links = sorted(set(extracted.get("igLinks") or []))

                saved_shot = None
                if screenshot_path and (len(text) < 180 or screenshot_path.endswith(".force.png")):
                    os.makedirs(os.path.dirname(screenshot_path) or ".", exist_ok=True)
                    await page.screenshot(path=screenshot_path, full_page=True)
                    saved_shot = screenshot_path

                chash = compute_content_hash(title, text, json_ld)
                payload = PagePayload(
                    url=url,
                    title=title,
                    text=text,
                    json_ld=json_ld,
                    instagram_urls=ig_links,
                    content_hash=chash,
                    fetch_ms=int((time.time() - t0) * 1000),
                    screenshot_path=saved_shot,
                )
                return url, payload, None
            except Exception as e:
                return url, None, str(e)
            finally:
                try:
                    await page.close()
                except Exception:
                    pass

    def fetch_pages_concurrent(
        self,
        urls: List[str],
        shot_dir: str,
        concurrency: int = 4,
    ) -> Tuple[List[PagePayload], Dict[str, str]]:
        """Fetch multiple workshop URLs concurrently across tabs in the shared browser."""

        async def _run() -> Tuple[List[PagePayload], Dict[str, str]]:
            await self._ensure_browser_async()
            sem = asyncio.Semaphore(max(1, concurrency))
            tasks = [
                self._fetch_one_page_async(
                    url, os.path.join(shot_dir, f"{abs(hash(url))}.png"), sem
                )
                for url in urls
            ]
            results = await asyncio.gather(*tasks)
            payloads: List[PagePayload] = []
            errors: Dict[str, str] = {}
            for url, pl, err in results:
                if err or pl is None:
                    errors[url] = f"error: fetch failed: {err}"
                else:
                    payloads.append(pl)
            return payloads, errors

        return self._loop.run_until_complete(_run())

    async def _capture_full_screenshot_async(self, url: str, output_path: str) -> str:
        await self._ensure_browser_async()
        page = await self._context.new_page()
        page.set_default_timeout(self.page_timeout_ms)
        try:
            await page.goto(url, wait_until="domcontentloaded", timeout=self.page_timeout_ms)
            try:
                await page.wait_for_load_state("networkidle", timeout=6000)
            except Exception:
                pass
            await page.wait_for_timeout(1200)
            os.makedirs(os.path.dirname(output_path) or ".", exist_ok=True)
            await page.screenshot(path=output_path, full_page=True)
            return output_path
        finally:
            try:
                await page.close()
            except Exception:
                pass

    def capture_full_screenshot(self, url: str, output_path: str) -> str:
        """Explicitly capture a full-page screenshot (used only when vision fallback triggers)."""
        return self._loop.run_until_complete(self._capture_full_screenshot_async(url, output_path))
