#!/usr/bin/env python3
"""Field-by-field quality comparator: Old Pipeline (live API baseline) vs New Pipeline v2."""

from __future__ import annotations

import argparse
from collections import defaultdict
import json
import re
from typing import Any, Dict, List, Tuple


def _norm(s: Any) -> str:
    return re.sub(r"\s+", " ", str(s or "")).strip().lower()


def _parse_base_price(pricing_info: Any) -> str:
    m = re.search(r"₹\s*([0-9,]+)", str(pricing_info or ""))
    return m.group(1).replace(",", "") if m else ""


def flatten_baseline(baseline_json: Dict[str, Any]) -> List[Dict[str, Any]]:
    rows = []
    for grp in baseline_json.get("this_week", []):
        for w in grp.get("workshops", []):
            rows.append(w)
    for w in baseline_json.get("post_this_week", []):
        rows.append(w)
    return rows


def format_v2_date(td: Dict[str, Any]) -> str:
    months = ["", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    d, m = td.get("day"), td.get("month")
    if not d or not m:
        return ""
    return f"{d} {months[m]}"


def norm_baseline_date(date_str: str) -> str:
    m = re.match(r"^(\d+)(?:st|nd|rd|th)?\s+([A-Za-z]+)", (date_str or "").strip())
    if not m:
        return _norm(date_str)
    return f"{int(m.group(1))} {m.group(2)[:3].capitalize()}"


def format_v2_time(td: Dict[str, Any]) -> str:
    st, en = td.get("start_time"), td.get("end_time")
    if st and en:
        return f"{st} - {en}"
    return st or ""


def _key(studio_id: str, song: str, date_norm: str) -> Tuple[str, str, str]:
    return (_norm(studio_id), _norm(song), _norm(date_norm))


def compare(baseline_path: str, v2_path: str) -> Dict[str, Any]:
    with open(baseline_path) as fh:
        base_raw = json.load(fh)
    with open(v2_path) as fh:
        v2_raw = json.load(fh)

    base_rows = flatten_baseline(base_raw)
    v2_studios = v2_raw.get("studios", {})

    base_by_studio = defaultdict(list)
    for w in base_rows:
        sid = w.get("studio_id", "")
        if sid in v2_studios:
            base_by_studio[sid].append(w)

    summary = {
        "v2_elapsed_s": v2_raw.get("total_elapsed_s"),
        "studios": {},
        "totals": {
            "old_count": 0,
            "v2_count": 0,
            "exact_matches": 0,
            "only_in_old": 0,
            "only_in_v2": 0,
            "old_artist_matched": 0,
            "v2_artist_matched": 0,
        },
    }

    for sid, sdata in v2_studios.items():
        old_list = base_by_studio[sid]
        v2_list = sdata.get("docs", [])

        old_map = {}
        for w in old_list:
            k = _key(sid, w.get("song", ""), norm_baseline_date(w.get("date", "")))
            old_map[k] = w

        v2_map = {}
        for d in v2_list:
            td = (d.get("time_details") or [{}])[0]
            k = _key(sid, d.get("song", ""), format_v2_date(td))
            v2_map[k] = d

        matched_keys = sorted(set(old_map) & set(v2_map))
        only_old_keys = sorted(set(old_map) - set(v2_map))
        only_v2_keys = sorted(set(v2_map) - set(old_map))

        diffs = []
        for k in matched_keys:
            o = old_map[k]
            n = v2_map[k]
            td = (n.get("time_details") or [{}])[0]
            o_price = _parse_base_price(o.get("pricing_info"))
            n_price = _parse_base_price(n.get("pricing_info"))
            o_aids = sorted(o.get("artist_id_list") or [])
            n_aids = sorted(n.get("artist_id_list") or [])
            field_diffs = {}
            if o_price != n_price:
                field_diffs["base_price"] = {"old": o_price, "v2": n_price}
            if o_aids != n_aids:
                field_diffs["artist_ids"] = {"old": o_aids, "v2": n_aids}
            if _norm(o.get("payment_link")) != _norm(n.get("payment_link")):
                field_diffs["payment_link"] = {"old": o.get("payment_link"), "v2": n.get("payment_link")}
            if field_diffs:
                diffs.append(
                    {
                        "song": k[1],
                        "date": k[2],
                        "old_time": o.get("time"),
                        "v2_time": format_v2_time(td),
                        "diffs": field_diffs,
                    }
                )

        old_matched_artists = sum(1 for w in old_list if w.get("artist_id_list"))
        v2_matched_artists = sum(1 for d in v2_list if d.get("artist_id_list"))

        summary["studios"][sid] = {
            "name": sdata.get("studio_name"),
            "old_count": len(old_list),
            "v2_count": len(v2_list),
            "matched": len(matched_keys),
            "only_in_old": [
                {"song": old_map[k].get("song"), "by": old_map[k].get("by"), "date": old_map[k].get("date"), "link": old_map[k].get("payment_link")}
                for k in only_old_keys
            ],
            "only_in_v2": [
                {"song": v2_map[k].get("song"), "by": v2_map[k].get("by"), "date": format_v2_date((v2_map[k].get("time_details") or [{}])[0]), "link": v2_map[k].get("payment_link")}
                for k in only_v2_keys
            ],
            "field_diffs": diffs,
            "old_artist_matched": old_matched_artists,
            "v2_artist_matched": v2_matched_artists,
            "stats": sdata.get("stats"),
            "ignored": sdata.get("ignored"),
        }

        summary["totals"]["old_count"] += len(old_list)
        summary["totals"]["v2_count"] += len(v2_list)
        summary["totals"]["exact_matches"] += len(matched_keys)
        summary["totals"]["only_in_old"] += len(only_old_keys)
        summary["totals"]["only_in_v2"] += len(only_v2_keys)
        summary["totals"]["old_artist_matched"] += old_matched_artists
        summary["totals"]["v2_artist_matched"] += v2_matched_artists

    return summary


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline", required=True)
    parser.add_argument("--v2", required=True)
    parser.add_argument("--out", default=None)
    args = parser.parse_args()

    res = compare(args.baseline, args.v2)
    print(json.dumps(res, indent=2))
    if args.out:
        with open(args.out, "w") as fh:
            json.dump(res, fh, indent=2)


if __name__ == "__main__":
    main()
