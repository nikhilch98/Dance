"""Text-first Claude Code structured extractor with automatic Vision fallback.

- Text mode (default): passes clean rendered DOM text + JSON-LD straight into
  `claude -p --tools ""` -> single LLM turn, zero image tokens, ~2-4s/page.
- Vision fallback: triggered ONLY if page text is sparse (<180 chars) or if the
  text extractor sets `needs_vision=true`; slices a full-page screenshot into
  overlapping tiles and runs `claude -p --tools Read --allowedTools "Read(./*)"`.
"""

from __future__ import annotations

from datetime import datetime
import json
import os
import shutil
import subprocess
import tempfile
import time
from typing import Dict, Optional

import pytz

from pipeline.browser import PagePayload
from pipeline.models import IST, RawExtraction, StudioSpec


CLAUDE_ENV_ALLOWLIST = {"PATH", "HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE", "TERM", "TMPDIR", "SHELL"}
CLAUDE_ENV_PREFIXES = ("CLAUDE_", "ANTHROPIC_", "XDG_")

SCREENSHOT_TILE_HEIGHT = 1800
SCREENSHOT_TILE_OVERLAP = 150
SCREENSHOT_MAX_TILES = 8
MAX_TEXT_CHARS = 18000


def find_claude_cli() -> Optional[str]:
    candidates = [
        os.environ.get("NACHNA_CLAUDE_CLI"),
        shutil.which("claude"),
        os.path.expanduser("~/.local/bin/claude"),
        "/usr/local/bin/claude",
        "/opt/homebrew/bin/claude",
    ]
    return next((c for c in candidates if c and os.path.isfile(c) and os.access(c, os.X_OK)), None)


def claude_subprocess_env() -> Dict[str, str]:
    return {
        k: v
        for k, v in os.environ.items()
        if (k in CLAUDE_ENV_ALLOWLIST or k.startswith(CLAUDE_ENV_PREFIXES))
        and k not in ("CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT")
    }


def current_date_ist_str() -> str:
    return datetime.now(IST).strftime("%Y-%m-%d (%A, %B %d, %Y)")


def _build_system_prompt(studio: StudioSpec, today_str: str) -> str:
    city_label = studio.city_label or studio.city
    return f"""You extract structured {city_label} dance workshop data from a registration page.
Today (IST): {today_str}

CORE RULES:
1. Valid only if it is a bookable {city_label} dance event (workshop, intensive, or regulars) with at least one session on or after today.
   - Closed, sold-out-entirely, deactivated, 404, non-{city_label}, or past-only pages -> is_valid=false, sessions=[], invalid_reason="<brief reason>".
2. Each DISTINCT song/routine/session = its OWN entry in `sessions`. NEVER merge multiple songs.
3. Combos / bundles ("Both Sessions", "Both Classes", "Combo", "Full Day", "All Sessions") are PRICING OPTIONS, NOT separate sessions.
   - Put combo price in `combo_price_inr` and `combo_label` on each individual song session.
4. Dates & Times:
   - Output `date_iso` as YYYY-MM-DD. If year is omitted, choose the year that puts the date CLOSEST to today ({today_str}); NEVER push a recently past date into next year.
   - Output `start_time_24h` and `end_time_24h` as 24-hour HH:MM (e.g. "17:00", "19:00"). If duration is given (e.g. "2 hours"), compute `end_time_24h`.
   - Drop sessions whose date is strictly before today. If none remain, is_valid=false, invalid_reason="past event".
5. Pricing:
   - Extract integer INR values in `tiers` (base workshop fee only — EXCLUDE GST, service fees, convenience/platform fees).
   - Keep tier labels short ("Early Bird", "First 15", "Regular", "OTS", "Single").
6. Artists:
   - Output each choreographer's clean name in `artists` (e.g. ["Vikas Paudel"] or ["Prateek", "Sagar"], or ["Twin Me Not (Antra & Aanchal)"]).
   - Include any choreographer Instagram links/handles visible on the page in `artist_instagram_urls`.
7. If key details (song, date, time, or price) are missing from the page text and clearly live inside an image/poster instead, set `needs_vision=true`.

STUDIO-SPECIFIC HINTS ({studio.name}):
{studio.hints.strip()}
"""


class WorkshopExtractor:
    def __init__(self, model: str = "sonnet", timeout_seconds: int = 180):
        self.model = model
        self.timeout_seconds = timeout_seconds
        self.cli = find_claude_cli()
        if not self.cli:
            raise RuntimeError("Claude Code CLI not found (install claude or set NACHNA_CLAUDE_CLI)")
        self._schema_str = json.dumps(RawExtraction.model_json_schema(), separators=(",", ":"))

    def _run_claude(
        self,
        prompt: str,
        system_prompt: str,
        cwd: str,
        allow_read_tiles: bool = False,
    ) -> RawExtraction:
        cmd = [
            self.cli,
            "-p",
            prompt,
            "--output-format",
            "json",
            "--json-schema",
            self._schema_str,
            "--model",
            self.model,
            "--system-prompt",
            system_prompt,
            "--permission-mode",
            "dontAsk",
            "--setting-sources",
            "",
            "--strict-mcp-config",
            "--disable-slash-commands",
            "--no-session-persistence",
        ]
        if allow_read_tiles:
            cmd.extend(["--tools", "Read", "--allowedTools", "Read(./*)"])
        else:
            cmd.extend(["--tools", ""])

        last_err: Optional[Exception] = None
        for attempt in range(1, 3):
            try:
                proc = subprocess.run(
                    cmd,
                    cwd=cwd,
                    env=claude_subprocess_env(),
                    stdin=subprocess.DEVNULL,
                    capture_output=True,
                    text=True,
                    timeout=self.timeout_seconds,
                )
                try:
                    result = json.loads(proc.stdout)
                except ValueError:
                    detail = (proc.stderr or proc.stdout or "").strip().splitlines()[-1:] or ["no output"]
                    raise RuntimeError(f"Claude CLI exit {proc.returncode}: {detail[0][:240]}")

                if result.get("is_error") or result.get("subtype") != "success":
                    raise RuntimeError(f"Claude error: {str(result.get('result') or result.get('subtype'))[:240]}")

                data = result.get("structured_output")
                if data is None:
                    data = json.loads(result.get("result") or "")
                return RawExtraction.model_validate(data)
            except Exception as e:
                last_err = e
                if attempt < 2:
                    time.sleep(2 * attempt)
        raise last_err  # type: ignore[misc]

    def extract_from_text(self, studio: StudioSpec, payload: PagePayload) -> RawExtraction:
        sys_prompt = _build_system_prompt(studio, current_date_ist_str())
        clipped_text = payload.text[:MAX_TEXT_CHARS]
        parts = [
            f"URL: {payload.url}",
            f"PAGE TITLE: {payload.title}",
        ]
        if payload.instagram_urls:
            parts.append("INSTAGRAM LINKS ON PAGE:\n" + "\n".join(payload.instagram_urls[:10]))
        if payload.json_ld:
            parts.append("JSON-LD:\n" + "\n".join(payload.json_ld)[:3000])
        parts.append("RENDERED PAGE TEXT:\n" + clipped_text)
        user_prompt = "\n\n".join(parts)

        work = tempfile.mkdtemp(prefix="nachna-v2-txt-")
        try:
            return self._run_claude(user_prompt, sys_prompt, cwd=work, allow_read_tiles=False)
        finally:
            shutil.rmtree(work, ignore_errors=True)

    def extract_from_screenshot(self, studio: StudioSpec, url: str, screenshot_path: str) -> RawExtraction:
        from PIL import Image

        sys_prompt = _build_system_prompt(studio, current_date_ist_str())
        work = tempfile.mkdtemp(prefix="nachna-v2-vis-")
        try:
            image = Image.open(screenshot_path)
            width, height = image.size
            files, top = [], 0
            while len(files) < SCREENSHOT_MAX_TILES:
                name = f"page_{len(files) + 1}.png"
                image.crop((0, top, width, min(height, top + SCREENSHOT_TILE_HEIGHT))).save(os.path.join(work, name))
                files.append(name)
                if top + SCREENSHOT_TILE_HEIGHT >= height:
                    break
                top += SCREENSHOT_TILE_HEIGHT - SCREENSHOT_TILE_OVERLAP

            listing = "\n".join(f"- {name} (part {i} of {len(files)})" for i, name in enumerate(files, 1))
            user_prompt = (
                f"URL: {url}\n"
                "A full-page screenshot of the workshop page is in the current directory. "
                "Inspect every part using the Read tool, then return the structured extraction.\n\n"
                + listing
            )
            return self._run_claude(user_prompt, sys_prompt, cwd=work, allow_read_tiles=True)
        finally:
            shutil.rmtree(work, ignore_errors=True)
