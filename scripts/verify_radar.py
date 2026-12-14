#!/usr/bin/env python3
"""
Windows Local Verifier for HK Bus Home Radar (KMB + Citybus).
Tests the exact same spatial matching + live ETA + joint-route merging + fastest-home
algorithm used in Shared/Services/RadarEngine.swift!

Usage:
    python scripts/verify_radar.py
    python scripts/verify_radar.py --from 22.2800,114.1845 --to 22.3132,114.2258 --radius 500
"""

import argparse
import json
import math
import subprocess
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

INDEX_URL = "https://data.hkbus.app/routeFareList.min.json"
INDEX_FALLBACK_URL = "https://raw.githubusercontent.com/hkbus/hk-bus-crawling/gh-pages/routeFareList.min.json"
KMB_ETA_BASE = "https://data.etabus.gov.hk/v1/transport/kmb/eta"
CTB_ETA_BASE = "https://rt.data.gov.hk/v2/transport/citybus/eta/CTB"
CACHE_FILE = Path(__file__).parent / ".hk_bus_index_cache.json"


def haversine_meters(lat1, lng1, lat2, lng2):
    r = 6371000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def load_index():
    if CACHE_FILE.exists():
        print(f"[Index] Loading cached index: {CACHE_FILE}")
        return json.loads(CACHE_FILE.read_text(encoding="utf-8"))
    print(f"[Index] Downloading {INDEX_URL} ...")
    try:
        req = urllib.request.Request(INDEX_URL, headers={"User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) TransitApp/1.0"})
        with urllib.request.urlopen(req, timeout=30) as resp:
            raw = resp.read()
    except Exception as e:
        print(f"[Index] Primary failed ({e}), trying fallback {INDEX_FALLBACK_URL} ...")
        req = urllib.request.Request(INDEX_FALLBACK_URL, headers={"User-Agent": "TransitApp-Verifier/1.0"})
        with urllib.request.urlopen(req, timeout=30) as resp:
            raw = resp.read()
    CACHE_FILE.write_bytes(raw)
    return json.loads(raw.decode("utf-8"))


def fetch_json(url):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "TransitApp-Verifier/1.0"})
        with urllib.request.urlopen(req, timeout=6) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        # Fallback to system curl (uses Windows Schannel cert store for gov.hk chains)
        try:
            out = subprocess.check_output(["curl.exe", "-s", "--max-time", "6", url], timeout=8)
            return json.loads(out.decode("utf-8"))
        except Exception as e:
            return {"data": [], "_error": str(e)}


def parse_iso(s):
    if not s:
        return None
    try:
        return datetime.fromisoformat(s.replace("Z", "+00:00"))
    except Exception:
        return None


def main():
    parser = argparse.ArgumentParser(description="Verify HK Bus Home Radar algorithm on real HK APIs")
    # Default: Causeway Bay SOGO -> Kwun Tong APM
    parser.add_argument("--from", dest="origin", default="22.2800,114.1845", help="Current lat,lng")
    parser.add_argument("--to", dest="dest", default="22.3122,114.2251", help="Home lat,lng")
    parser.add_argument("--radius", type=float, default=500.0, help="Walk radius in meters")
    args = parser.parse_args()

    o_lat, o_lng = map(float, args.origin.split(","))
    d_lat, d_lng = map(float, args.dest.split(","))

    data = load_index()
    stop_list = data["stopList"]
    route_list = data["routeList"]

    origin_stops = {}
    dest_stops = {}
    for sid, s in stop_list.items():
        lat, lng = s["location"]["lat"], s["location"]["lng"]
        do = haversine_meters(o_lat, o_lng, lat, lng)
        if do <= args.radius:
            origin_stops[sid] = (s, do)
        dd = haversine_meters(d_lat, d_lng, lat, lng)
        if dd <= args.radius:
            dest_stops[sid] = (s, dd)

    print(f"[Match] Nearby origin stops: {len(origin_stops)} | Nearby dest stops: {len(dest_stops)}")

    matches = {}
    for rkey, r in route_list.items():
        cos = [c for c in r.get("co", []) if c in ("kmb", "ctb")]
        if not cos:
            continue
        best_pair = None
        kmb_bid = None
        ctb_bid = None
        for co in cos:
            stops = r.get("stops", {}).get(co, [])
            b_candidates = [(idx, sid, origin_stops[sid][1]) for idx, sid in enumerate(stops) if sid in origin_stops]
            a_candidates = [(idx, sid, dest_stops[sid][1]) for idx, sid in enumerate(stops) if sid in dest_stops]
            for bi, bsid, bdist in b_candidates:
                for ai, asid, adist in a_candidates:
                    if bi < ai:
                        score = bdist + adist
                        if co == "kmb" and kmb_bid is None:
                            kmb_bid = bsid
                        if co == "ctb" and ctb_bid is None:
                            ctb_bid = bsid
                        if best_pair is None or score < best_pair[0]:
                            best_pair = (score, co, bsid, asid, ai - bi, len(stops))
        if best_pair:
            matches[rkey] = (r, best_pair, kmb_bid, ctb_bid)

    print(f"[Match] Found {len(matches)} direct KMB/CTB routes! Querying live ETAs for top 8...\n")

    now = datetime.now(timezone.utc)
    results = []
    shortlisted = sorted(matches.values(), key=lambda x: x[1][0] + x[1][4] * 180)[:8]

    for r, (_, _, bsid, asid, stops_between, total_stops), kmb_bid, ctb_bid in shortlisted:
        route_no = r["route"]
        service_type = r.get("serviceType") or "1"
        bound = r.get("bound") or {}
        arrivals = []

        if kmb_bid:
            payload = fetch_json(f"{KMB_ETA_BASE}/{kmb_bid}/{route_no}/{service_type}")
            for item in payload.get("data", []):
                if bound.get("kmb") and item.get("dir") != bound.get("kmb"):
                    continue
                dt = parse_iso(item.get("eta"))
                if dt and (dt - now).total_seconds() > -60:
                    arrivals.append(("九", dt))

        if ctb_bid:
            payload = fetch_json(f"{CTB_ETA_BASE}/{ctb_bid}/{route_no}")
            for item in payload.get("data", []):
                if bound.get("ctb") and item.get("dir") != bound.get("ctb"):
                    continue
                dt = parse_iso(item.get("eta"))
                if dt and (dt - now).total_seconds() > -60:
                    arrivals.append(("城", dt))

        arrivals.sort(key=lambda x: x[1])
        bstop, walk_to_m = origin_stops[bsid]
        astop, walk_from_m = dest_stops[asid]
        walk_to_min = max(1, math.ceil((walk_to_m * 1.3) / 75.0))
        walk_from_min = max(1, math.ceil((walk_from_m * 1.3) / 75.0))

        catchable = [(op, max(0, int((dt - now).total_seconds() // 60))) for op, dt in arrivals if int((dt - now).total_seconds() // 60) >= walk_to_min]
        jt = float(r["jt"]) if r.get("jt") else None
        ride_min = (jt * (stops_between / max(1, total_stops - 1))) if jt else max(4.0, stops_between * 2.0)
        total_min = (max(walk_to_min, catchable[0][1]) + ride_min + walk_from_min) if catchable else 999.0

        results.append((total_min, route_no, bstop["name"]["zh"], astop["name"]["zh"], walk_to_min, stops_between, catchable[:3]))

    results.sort(key=lambda x: x[0])
    for idx, (tot, rno, bname, aname, wmin, sb, etas) in enumerate(results[:5], 1):
        eta_str = " / ".join(f"{op}{m}分" for op, m in etas) if etas else "暫無班次"
        tot_str = f"約 {tot:.0f} 分到" if tot < 900 else "服務已結束"
        print(f"#{idx} [{rno:>4}] {bname} -> {aname} | 步行{wmin}分 · {sb}站 · {tot_str} | ETA: {eta_str}")


if __name__ == "__main__":
    main()
