#!/usr/bin/env python3
"""Nachna Workshop Refresh Pipeline v2.

Declarative studios.yaml + single shared Playwright browser + text/JSON-first
extraction (automatic vision fallback) + content-hash caching + deterministic
normalization + safe atomic MongoDB replacement.

Examples:
    # Dry-run all studios locally using a saved artists snapshot (no DB writes):
    venv/bin/python scripts/refresh_workshops_v2.py --studio all --dry-run \
        --artists-file baseline_artists.json --output v2_output.json

    # Production run on EC2 (writes atomically to MongoDB Atlas):
    venv/bin/python scripts/refresh_workshops_v2.py --env prod --studio all
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime
import json
import os
import sys
import tempfile
import time
from typing import Any, Dict, List, Optional
import urllib.request
import yaml

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, PROJECT_ROOT)

from pipeline.artist_matcher import ArtistMatcher
from pipeline.browser import BrowserSession, PagePayload, ScrapeError
from pipeline.cache import ExtractionCache
from pipeline.extractor import WorkshopExtractor
from pipeline.models import IST, StudioSpec, build_workshop_docs


def load_studios_config(config_path: str) -> List[StudioSpec]:
    with open(config_path, "r") as fh:
        raw = yaml.safe_load(fh)
    return [StudioSpec.model_validate(item) for item in raw.get("studios", [])]


def load_artists(env: Optional[str], artists_file: Optional[str], mongo_client: Any) -> List[Dict]:
    if artists_file and os.path.exists(artists_file):
        with open(artists_file, "r") as fh:
            return json.load(fh)
    if mongo_client is not None:
        return list(
            mongo_client["discovery"]["artists_v2"].find(
                {}, {"artist_id": 1, "artist_name": 1, "artist_aliases": 1, "instagram_link": 1}
            )
        )
    # Fallback: fetch public artists list from nachna.com
    req = urllib.request.Request("https://nachna.com/api/artists", headers={"User-Agent": "NachnaPipelineV2/1.0"})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.loads(r.read().decode())


def load_choreo_links(mongo_client: Any) -> Dict[tuple, str]:
    if mongo_client is None:
        return {}
    return {
        (cl["song"].lower(), tuple(sorted(cl.get("artist_id_list", [])))): cl["choreo_insta_link"]
        for cl in mongo_client["discovery"]["choreo_links"].find(
            {"choreo_insta_link": {"$exists": True, "$ne": None}}
        )
        if cl.get("song")
    }


def replace_studio_workshops_atomic(
    mongo_client: Any,
    studio_id: str,
    docs: List[Dict[str, Any]],
    failed_links: Dict[str, str],
) -> Optional[str]:
    """Safe insert-then-delete with 50% drop guard (matches v1 safety guarantees)."""
    from utils.utils import generate_uuid

    collection = mongo_client["discovery"]["workshops_v2"]
    existing_count = collection.count_documents({"studio_id": studio_id})
    error = f"{len(failed_links)} link(s) failed for {studio_id}" if failed_links else None

    if failed_links and len(docs) < 0.5 * existing_count:
        return (
            f"SKIPPED REPLACE for {studio_id}: {len(failed_links)} link(s) failed and only "
            f"{len(docs)} extracted vs {existing_count} existing"
        )

    run_id = generate_uuid()
    stale_filter: Dict[str, Any] = {
        "studio_id": studio_id,
        "is_archived": {"$ne": True},
        "managed_by_admin": {"$ne": True},
        "refresh_run_id": {"$ne": run_id},
    }
    if failed_links:
        stale_filter["payment_link"] = {"$nin": list(failed_links)}

    if docs:
        for d in docs:
            d["refresh_run_id"] = run_id
        try:
            collection.insert_many(docs)
        except Exception:
            collection.delete_many({"studio_id": studio_id, "refresh_run_id": run_id})
            raise

    deleted = collection.delete_many(stale_filter).deleted_count
    print(f"[{studio_id}] Inserted {len(docs)}, deleted {deleted} stale docs")
    return error


def run_studio(
    studio: StudioSpec,
    browser: BrowserSession,
    extractor: WorkshopExtractor,
    cache: ExtractionCache,
    artist_matcher: ArtistMatcher,
    choreo_links: Dict[tuple, str],
    use_cache: bool = True,
    ai_workers: int = 3,
    fetch_concurrency: int = 4,
) -> Dict[str, Any]:
    t0 = time.time()
    print(f"\n=== [{studio.name}] Scraping links from {studio.start_url} ===", flush=True)
    try:
        links = browser.scrape_studio_links(studio)
    except ScrapeError as e:
        print(f"[{studio.id}] SCRAPE ERROR: {e}", flush=True)
        return {
            "studio_id": studio.id,
            "studio_name": studio.name,
            "links_found": 0,
            "docs": [],
            "ignored": {},
            "failed_links": {},
            "missing_artists": [],
            "stats": {"text": 0, "vision": 0, "cache": 0, "elapsed_s": round(time.time() - t0, 1)},
            "error": str(e),
        }

    print(
        f"[{studio.id}] Found {len(links)} links; fetching rendered DOM ({min(fetch_concurrency, len(links))} tabs concurrently)...",
        flush=True,
    )

    # Step 1: Fetch rendered DOM concurrently across tabs in the single shared Playwright browser
    shot_dir = tempfile.mkdtemp(prefix=f"nachna-shots-{studio.slug}-")
    payloads, failed_links = browser.fetch_pages_concurrent(links, shot_dir, concurrency=fetch_concurrency)
    ignored: Dict[str, str] = dict(failed_links)

    # Step 2: Check content-hash cache and run AI extraction in parallel for cache misses
    stats = {"text": 0, "vision": 0, "cache": 0}
    results_by_url: Dict[str, tuple[Any, str, PagePayload]] = {}
    need_ai: List[PagePayload] = []

    for pl in payloads:
        if use_cache:
            cached = cache.get(pl.url, pl.content_hash)
            if cached is not None:
                stats["cache"] += 1
                results_by_url[pl.url] = (cached, "cache", pl)
                continue
        need_ai.append(pl)

    print(
        f"[{studio.id}] Fetched {len(payloads)} pages ({stats['cache']} cache hits, {len(need_ai)} to extract)...",
        flush=True,
    )

    def _extract_one(pl: PagePayload):
        if pl.is_sparse_text and pl.screenshot_path:
            ext = extractor.extract_from_screenshot(studio, pl.url, pl.screenshot_path)
            return pl, ext, "vision"
        ext = extractor.extract_from_text(studio, pl)
        return pl, ext, "text"

    need_vision_fallback: List[PagePayload] = []
    if need_ai:
        with ThreadPoolExecutor(max_workers=max(1, min(ai_workers, len(need_ai)))) as pool:
            futs = [pool.submit(_extract_one, pl) for pl in need_ai]
            for fut in as_completed(futs):
                try:
                    pl, ext, mode = fut.result()
                    if mode == "text" and ext.needs_vision:
                        need_vision_fallback.append(pl)
                    else:
                        stats[mode] += 1
                        results_by_url[pl.url] = (ext, mode, pl)
                        cache.put(pl.url, pl.content_hash, ext, mode)
                except Exception as e:
                    # Identify which link failed via exception context if needed
                    print(f"[{studio.id}] AI extraction error: {e}", flush=True)

        # Record any link from need_ai that didn't land in results or vision queue
        for pl in need_ai:
            if pl.url not in results_by_url and pl not in need_vision_fallback:
                failed_links[pl.url] = "error: AI extraction failed"
                ignored[pl.url] = failed_links[pl.url]

    # Step 3: Vision fallback ONLY for pages where text extraction requested it
    for pl in need_vision_fallback:
        try:
            shot_path = pl.screenshot_path or browser.capture_full_screenshot(
                pl.url, os.path.join(shot_dir, f"vis_{abs(hash(pl.url))}.png")
            )
            ext = extractor.extract_from_screenshot(studio, pl.url, shot_path)
            stats["vision"] += 1
            results_by_url[pl.url] = (ext, "vision", pl)
            cache.put(pl.url, pl.content_hash, ext, "vision")
        except Exception as e:
            failed_links[pl.url] = f"error: vision fallback failed: {e}"
            ignored[pl.url] = failed_links[pl.url]

    # Clean up temp screenshots
    try:
        import shutil
        shutil.rmtree(shot_dir, ignore_errors=True)
    except Exception:
        pass

    # Step 4: Deterministic normalization & past-date filtering
    all_docs: List[Dict[str, Any]] = []
    missing_artists: List[tuple[str, Optional[str]]] = []
    today_ist = datetime.now(IST).date()

    for link in links:
        if link not in results_by_url:
            continue
        ext, mode, pl = results_by_url[link]
        if not ext.is_valid:
            ignored[link] = ext.invalid_reason or "invalid event"
            continue
        docs, past_reasons, missing = build_workshop_docs(
            studio=studio,
            link=link,
            extraction=ext,
            artist_matcher=artist_matcher,
            choreo_links_map=choreo_links,
            content_hash=pl.content_hash,
            extraction_mode=mode,
            today_ist=today_ist,
        )
        if not docs and past_reasons:
            ignored[link] = past_reasons[0]
        else:
            all_docs.extend(docs)
            missing_artists.extend(missing)

    elapsed = round(time.time() - t0, 1)
    stats["elapsed_s"] = elapsed
    print(
        f"[{studio.id}] Done in {elapsed}s -> {len(all_docs)} valid workshops "
        f"(text={stats['text']}, vision={stats['vision']}, cache={stats['cache']}, "
        f"ignored={len(ignored)}, failed={len(failed_links)})",
        flush=True,
    )
    return {
        "studio_id": studio.id,
        "studio_name": studio.name,
        "links_found": len(links),
        "docs": all_docs,
        "ignored": ignored,
        "failed_links": failed_links,
        "missing_artists": [list(x) for x in missing_artists],
        "stats": stats,
        "error": f"{len(failed_links)} link(s) failed" if failed_links else None,
    }


def main():
    parser = argparse.ArgumentParser(description="Nachna Workshop Refresh Pipeline v2")
    parser.add_argument("--studio", default="all", help="Studio slug (all, manifest, vins, dna, danceinn, ...)")
    parser.add_argument("--env", choices=["prod", "dev"], default="prod")
    parser.add_argument("--model", default=os.environ.get("NACHNA_CLAUDE_MODEL", "sonnet"))
    parser.add_argument("--workers", type=int, default=3, help="Parallel AI extraction workers per studio")
    parser.add_argument("--fetch-concurrency", type=int, default=4, help="Concurrent browser tabs per studio")
    parser.add_argument("--dry-run", action="store_true", help="Do not write to MongoDB")
    parser.add_argument("--no-cache", action="store_true", help="Bypass content-hash extraction cache")
    parser.add_argument("--cache-file", default=None, help="Local JSON cache file path (for dry-run testing)")
    parser.add_argument("--artists-file", default=None, help="Optional local artists JSON snapshot")
    parser.add_argument("--output", default=None, help="Write full run report + extracted docs to JSON")
    parser.add_argument("--config", default=os.path.join(PROJECT_ROOT, "studios.yaml"))
    args = parser.parse_args()

    all_studios = load_studios_config(args.config)
    if args.studio == "all":
        selected = all_studios
    else:
        selected = [s for s in all_studios if args.studio in (s.slug, s.id)]
        if not selected:
            raise SystemExit(f"Unknown studio '{args.studio}'. Available: {[s.slug for s in all_studios]}")

    mongo_client = None
    if not args.dry_run:
        from utils.utils import DatabaseManager
        mongo_client = DatabaseManager.get_mongo_client(args.env)

    artists = load_artists(args.env, args.artists_file, mongo_client)
    artist_matcher = ArtistMatcher(artists)
    choreo_links = load_choreo_links(mongo_client)
    cache = ExtractionCache(mongo_client=mongo_client, file_path=args.cache_file)
    extractor = WorkshopExtractor(model=args.model)

    t_start = time.time()
    report: Dict[str, Any] = {
        "pipeline_version": 2,
        "model": args.model,
        "dry_run": args.dry_run,
        "started_at_ist": datetime.now(IST).isoformat(),
        "studios": {},
        "total_workshops": 0,
        "errors": [],
    }

    with BrowserSession() as browser:
        for studio in selected:
            res = run_studio(
                studio=studio,
                browser=browser,
                extractor=extractor,
                cache=cache,
                artist_matcher=artist_matcher,
                choreo_links=choreo_links,
                use_cache=not args.no_cache,
                ai_workers=args.workers,
                fetch_concurrency=args.fetch_concurrency,
            )
            if not args.dry_run and mongo_client is not None and not (res["error"] and res["links_found"] == 0):
                db_err = replace_studio_workshops_atomic(
                    mongo_client, studio.id, res["docs"], res["failed_links"]
                )
                if db_err:
                    res["error"] = db_err

            report["studios"][studio.id] = res
            report["total_workshops"] += len(res["docs"])
            if res["error"]:
                report["errors"].append(f"{studio.id}: {res['error']}")

    report["total_elapsed_s"] = round(time.time() - t_start, 1)
    print(
        f"\n=== Pipeline v2 Complete in {report['total_elapsed_s']}s | "
        f"{report['total_workshops']} workshops | {len(report['errors'])} error(s) ==="
    )

    if args.output:
        os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
        with open(args.output, "w") as fh:
            json.dump(report, fh, indent=2, default=str)
        print(f"Saved report to {args.output}")

    if report["errors"] and not args.dry_run:
        sys.exit(1)


if __name__ == "__main__":
    main()
