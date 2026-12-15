"""Content-hash extraction cache (MongoDB or local JSON file).

Skips redundant AI calls when a workshop page's rendered text & JSON-LD
content_hash has not changed since the previous run.
"""

from __future__ import annotations

import json
import os
import time
from typing import Any, Dict, Optional

from pipeline.models import RawExtraction


CACHE_SCHEMA_VERSION = 2


class ExtractionCache:
    """Stores RawExtraction results keyed by (url, content_hash)."""

    def __init__(self, mongo_client: Any = None, file_path: Optional[str] = None, ttl_seconds: int = 7 * 86400):
        self._mongo = mongo_client
        self._file_path = file_path
        self._ttl = ttl_seconds
        self._mem: Dict[str, Dict[str, Any]] = {}
        if self._file_path and os.path.exists(self._file_path):
            try:
                with open(self._file_path, "r") as fh:
                    self._mem = json.load(fh)
            except Exception:
                self._mem = {}

    def get(self, url: str, content_hash: str) -> Optional[RawExtraction]:
        key = url.lower()
        now = time.time()
        entry = None

        if self._mongo is not None:
            doc = self._mongo["discovery"]["workshop_extraction_cache"].find_one({"url": key})
            if doc:
                entry = doc
        elif key in self._mem:
            entry = self._mem[key]

        if not entry:
            return None
        if entry.get("schema_version") != CACHE_SCHEMA_VERSION:
            return None
        if entry.get("content_hash") != content_hash:
            return None
        if now - float(entry.get("updated_at", 0)) > self._ttl:
            return None

        try:
            return RawExtraction.model_validate(entry["raw_extraction"])
        except Exception:
            return None

    def put(self, url: str, content_hash: str, extraction: RawExtraction, mode: str) -> None:
        key = url.lower()
        payload = {
            "url": key,
            "content_hash": content_hash,
            "schema_version": CACHE_SCHEMA_VERSION,
            "extraction_mode": mode,
            "raw_extraction": extraction.model_dump(),
            "updated_at": time.time(),
        }
        if self._mongo is not None:
            self._mongo["discovery"]["workshop_extraction_cache"].update_one(
                {"url": key}, {"$set": payload}, upsert=True
            )
        else:
            self._mem[key] = payload
            if self._file_path:
                os.makedirs(os.path.dirname(self._file_path) or ".", exist_ok=True)
                with open(self._file_path, "w") as fh:
                    json.dump(self._mem, fh, indent=2)
