"""Deterministic + fuzzy artist matcher against `discovery.artists_v2`."""

from __future__ import annotations

from difflib import SequenceMatcher
import re
from typing import Dict, List, Optional, Sequence, Set


def _norm(s: str) -> str:
    s = re.sub(r"[^a-z0-9\s]", " ", (s or "").lower())
    return re.sub(r"\s+", " ", s).strip()


def _extract_ig_handle(url_or_handle: str) -> Optional[str]:
    if not url_or_handle:
        return None
    s = url_or_handle.strip()
    m = re.search(r"instagram\.com/([A-Za-z0-9_.]+)", s, flags=re.IGNORECASE)
    if m:
        h = m.group(1).lower()
        return None if h in ("p", "reel", "reels", "stories", "explore") else h
    if s.startswith("@"):
        return s[1:].strip().lower() or None
    return None


class ArtistMatcher:
    """Matches choreographer names and Instagram links to canonical `artist_id`s."""

    def __init__(self, artists: Sequence[Dict]):
        self._id_map: Dict[str, str] = {}            # lower(artist_id) -> artist_id
        self._exact_map: Dict[str, str] = {}         # normalized name/alias -> artist_id
        self._first_name_map: Dict[str, Set[str]] = {}
        self._paren_member_map: Dict[str, Set[str]] = {}
        self._all_names: List[tuple[str, str]] = []  # (norm_name, artist_id)

        for a in artists:
            aid = a.get("artist_id") or a.get("id")
            if not aid:
                continue
            self._id_map[aid.lower()] = aid
            names = [a.get("artist_name") or a.get("name") or ""]
            names.extend(a.get("artist_aliases") or [])
            # Also handle-like variants without punctuation
            names.append(aid.replace("_", " ").replace(".", " "))

            # Extract handle from instagram_link if present
            ig = _extract_ig_handle(a.get("instagram_link") or "")
            if ig:
                self._id_map[ig] = aid

            for raw in names:
                n = _norm(raw)
                if not n:
                    continue
                self._exact_map.setdefault(n, aid)
                self._all_names.append((n, aid))
                # Track parenthetical sub-names e.g. "Twin Me Not (Antra & Aanchal)" -> "twin me not"
                base = _norm(raw.split("(")[0])
                if base and base != n:
                    self._exact_map.setdefault(base, aid)
                    self._all_names.append((base, aid))
                # Also index individual members inside parentheticals (e.g. "Antra" -> twinmenot)
                # in a dedicated map so generic words like "team" never falsely trigger fallback.
                m_paren = re.search(r"\(([^)]+)\)", raw)
                if m_paren:
                    for member in re.split(r"[&,/]|(?:\band\b)", m_paren.group(1), flags=re.IGNORECASE):
                        mn = _norm(member)
                        if mn and len(mn) >= 3:
                            self._paren_member_map.setdefault(mn.split()[0], set()).add(aid)
                tokens = base.split() if base else n.split()
                if tokens:
                    self._first_name_map.setdefault(tokens[0], set()).add(aid)

    def _match_single(self, name: str) -> Optional[str]:
        n = _norm(name)
        if not n:
            return None

        # 1. Exact ID match
        compact = n.replace(" ", "")
        if n in self._id_map:
            return self._id_map[n]
        if compact in self._id_map:
            return self._id_map[compact]

        # 2. Exact full name / alias match
        if n in self._exact_map:
            return self._exact_map[n]

        # 3. Single-token unique first-name match (only when unambiguous!)
        tokens = n.split()
        if len(tokens) == 1 and len(tokens[0]) >= 3:
            candidates = self._first_name_map.get(tokens[0], set())
            if len(candidates) == 1:
                return next(iter(candidates))
            if len(candidates) > 1:
                # Ambiguous first name (e.g. "prakhar", "sagar", "harsh") — don't fuzzy-guess a handle
                return None

        # 4. High-confidence fuzzy match (handles small typos like "shazeb sheikh" <-> "shazeb sheik")
        best_id: Optional[str] = None
        best_score = 0.0
        second_score = 0.0
        for cand_name, aid in self._all_names:
            # Avoid matching a 1-word query against a 2-word name with weak overlap
            if len(tokens) == 1 and len(cand_name.split()) > 1:
                continue
            score = SequenceMatcher(None, n, cand_name).ratio()
            if score > best_score:
                if aid != best_id:
                    second_score = best_score
                best_score = score
                best_id = aid
            elif aid != best_id and score > second_score:
                second_score = score

        if best_id and best_score >= 0.86 and (best_score - second_score) >= 0.04:
            return best_id

        # 5. Unique parenthetical member fallback (e.g. "Antra Chandna" -> "Twin Me Not (Antra & Aanchal)")
        if len(tokens) >= 2 and len(tokens[0]) >= 4:
            candidates = self._paren_member_map.get(tokens[0], set())
            if len(candidates) == 1:
                return next(iter(candidates))

        return None

    def match(self, raw_artists: Sequence[str], instagram_urls: Sequence[str] = ()) -> List[str]:
        matched: Set[str] = set()

        # Match explicit artist names first (avoids picking up unrelated footer IG handles)
        for raw in raw_artists or ():
            if not raw:
                continue
            whole = self._match_single(raw)
            if whole:
                matched.add(whole)
                continue
            base = raw.split("(")[0].strip()
            if base and base != raw:
                m_base = self._match_single(base)
                if m_base:
                    matched.add(m_base)
                    continue
            parts = re.split(
                r"\s+(?:x|×|&|and|feat\.?|featuring|ft\.?|with)\s+(?![^()]*\))",
                raw.strip(),
                flags=re.IGNORECASE,
            )
            for p in parts:
                m = self._match_single(p)
                if m:
                    matched.add(m)

        # Fallback to Instagram handles only if artist names didn't resolve
        if not matched:
            for u in instagram_urls or ():
                h = _extract_ig_handle(u)
                if h and h in self._id_map:
                    matched.add(self._id_map[h])

        return sorted(matched)
