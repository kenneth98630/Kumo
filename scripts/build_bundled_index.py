#!/usr/bin/env python3
"""
Builds a compact, read-only, journal-free KMB + Citybus SQLite index (`bus_index.sqlite`)
for bundling inside TransitApp.app (readable by both Main App and Widget Extension via ?immutable=1).
"""

import json
import os
import sqlite3
import sys
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

INDEX_URLS = [
    "https://data.hkbus.app/routeFareList.min.json",
    "https://raw.githubusercontent.com/hkbus/hk-bus-crawling/gh-pages/routeFareList.min.json",
]


def download_json() -> dict:
    last_err = None
    for url in INDEX_URLS:
        try:
            print(f"[build_bundled_index] Downloading {url} ...")
            req = urllib.request.Request(
                url,
                headers={"User-Agent": "TransitApp-CI/1.0"},
            )
            with urllib.request.urlopen(req, timeout=45) as resp:
                raw = resp.read()
            print(f"[build_bundled_index] Downloaded {len(raw):,} bytes")
            return json.loads(raw.decode("utf-8"))
        except Exception as exc:
            print(f"[build_bundled_index] Failed {url}: {exc}")
            last_err = exc
    raise RuntimeError(f"Unable to download HK bus index: {last_err}")


def parse_positive_fare(raw) -> float | None:
    """Parses a HK bus section fare string/number; returns None for null, empty, non-numeric, or <= 0."""
    if raw is None:
        return None
    if isinstance(raw, str):
        raw = raw.strip()
        if not raw:
            return None
    try:
        val = float(raw)
        if val > 0 and val < 1000:
            return round(val, 2)
    except (ValueError, TypeError):
        pass
    return None


def build_sqlite(payload: dict, out_path: Path) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    if out_path.exists():
        out_path.unlink()

    con = sqlite3.connect(str(out_path))
    cur = con.cursor()
    cur.executescript(
        """
        PRAGMA synchronous = OFF;
        PRAGMA journal_mode = MEMORY;
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE stops (
            id TEXT PRIMARY KEY,
            name_zh TEXT NOT NULL,
            name_en TEXT NOT NULL,
            lat REAL NOT NULL,
            lng REAL NOT NULL
        );
        CREATE TABLE routes (
            route_key TEXT PRIMARY KEY,
            route_no TEXT NOT NULL,
            co_csv TEXT NOT NULL,
            bound_kmb TEXT,
            bound_ctb TEXT,
            service_type TEXT NOT NULL,
            orig_zh TEXT NOT NULL,
            dest_zh TEXT NOT NULL,
            journey_mins REAL
        );
        CREATE TABLE route_stops (
            route_key TEXT NOT NULL,
            co TEXT NOT NULL,
            stop_id TEXT NOT NULL,
            seq INTEGER NOT NULL,
            fare REAL,
            fare_holiday REAL,
            PRIMARY KEY (route_key, co, seq)
        );
        """
    )

    route_list = payload.get("routeList", {})
    stop_list = payload.get("stopList", {})
    used_stops = set()
    route_count = 0

    for route_key, item in route_list.items():
        cos = [c for c in item.get("co", []) if c in ("kmb", "ctb")]
        if not cos:
            continue

        stops_by_co = item.get("stops") or {}
        fares_raw = item.get("fares") if isinstance(item.get("fares"), list) else []
        fares_hol_raw = item.get("faresHoliday") if isinstance(item.get("faresHoliday"), list) else []
        inserted_any = False
        for co in cos:
            sids = stops_by_co.get(co) or []
            if len(sids) < 2:
                continue
            for seq, sid in enumerate(sids, 1):
                idx = seq - 1
                fare_val = parse_positive_fare(fares_raw[idx]) if idx < len(fares_raw) else None
                fare_hol_val = parse_positive_fare(fares_hol_raw[idx]) if idx < len(fares_hol_raw) else None
                cur.execute(
                    "INSERT OR REPLACE INTO route_stops VALUES (?,?,?,?,?,?)",
                    (route_key, co, sid, seq, fare_val, fare_hol_val),
                )
                used_stops.add(sid)
                inserted_any = True

        if not inserted_any:
            continue

        route_count += 1
        bound = item.get("bound") or {}
        orig = item.get("orig") or {}
        dest = item.get("dest") or {}
        st_raw = item.get("serviceType")
        service_type = str(st_raw) if st_raw is not None else "1"
        jt_raw = item.get("jt")
        try:
            jt_val = float(jt_raw) if jt_raw is not None and float(jt_raw) > 0 else None
        except (ValueError, TypeError):
            jt_val = None

        cur.execute(
            "INSERT OR REPLACE INTO routes VALUES (?,?,?,?,?,?,?,?,?)",
            (
                route_key,
                item["route"],
                ",".join(cos),
                bound.get("kmb"),
                bound.get("ctb"),
                service_type,
                orig.get("zh", ""),
                dest.get("zh", ""),
                jt_val,
            ),
        )

    stop_count = 0
    for sid in used_stops:
        s = stop_list.get(sid)
        if not s:
            continue
        stop_count += 1
        cur.execute(
            "INSERT OR REPLACE INTO stops VALUES (?,?,?,?,?)",
            (
                sid,
                s["name"]["zh"],
                s["name"]["en"],
                float(s["location"]["lat"]),
                float(s["location"]["lng"]),
            ),
        )

    now = datetime.now(timezone.utc)
    version = f"v{now.strftime('%Y.%m.%d')}-bundled"
    meta_rows = [
        ("version", version),
        ("stop_count", str(stop_count)),
        ("route_count", str(route_count)),
        ("updated_at", now.isoformat()),
    ]
    cur.executemany("INSERT OR REPLACE INTO meta VALUES (?,?)", meta_rows)

    cur.executescript(
        """
        CREATE INDEX idx_stops_lat_lng ON stops(lat, lng);
        CREATE INDEX idx_routes_no ON routes(route_no COLLATE NOCASE);
        CREATE INDEX idx_route_stops_stop ON route_stops(stop_id);
        CREATE INDEX idx_route_stops_route ON route_stops(route_key, co);
        CREATE INDEX idx_route_stops_route_seq ON route_stops(route_key, co, seq);
        """
    )
    con.commit()

    # Strictly switch to DELETE journal mode and VACUUM so zero -wal / -shm files exist
    cur.execute("PRAGMA journal_mode = DELETE;")
    cur.execute("VACUUM;")
    con.commit()
    con.close()

    size_mb = os.path.getsize(out_path) / (1024 * 1024)
    print(f"[build_bundled_index] Built {out_path} ({size_mb:.2f} MB) | stops={stop_count} routes={route_count} version={version}")
    verify_sqlite(out_path)


def verify_sqlite(db_path: Path) -> None:
    """Runs strict integrity, journal-mode, row-count, and index checks for CI."""
    for suffix in ("-wal", "-shm", "-journal"):
        sidecar = Path(f"{db_path}{suffix}")
        if sidecar.exists():
            raise RuntimeError(f"Unexpected SQLite sidecar file exists: {sidecar}")

    con = sqlite3.connect(f"file:{db_path.as_posix()}?mode=ro", uri=True)
    try:
        cur = con.cursor()
        quick = cur.execute("PRAGMA quick_check;").fetchone()[0]
        if quick != "ok":
            raise RuntimeError(f"PRAGMA quick_check failed: {quick}")

        journal = cur.execute("PRAGMA journal_mode;").fetchone()[0].lower()
        if journal != "delete":
            raise RuntimeError(f"Expected journal_mode=delete, got {journal}")

        stops_n = cur.execute("SELECT COUNT(*) FROM stops;").fetchone()[0]
        routes_n = cur.execute("SELECT COUNT(*) FROM routes;").fetchone()[0]
        if stops_n < 5000 or routes_n < 1000:
            raise RuntimeError(f"Unexpectedly small index: stops={stops_n}, routes={routes_n}")

        required_indexes = {
            "idx_stops_lat_lng",
            "idx_routes_no",
            "idx_route_stops_stop",
            "idx_route_stops_route",
            "idx_route_stops_route_seq",
        }
        actual_indexes = {
            row[0]
            for row in cur.execute(
                "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%';"
            ).fetchall()
        }
        missing = required_indexes - actual_indexes
        if missing:
            raise RuntimeError(f"Missing required SQLite indexes: {sorted(missing)}")

        invalid_fares = cur.execute(
            "SELECT COUNT(*) FROM route_stops WHERE (fare IS NOT NULL AND fare <= 0) OR (fare_holiday IS NOT NULL AND fare_holiday <= 0);"
        ).fetchone()[0]
        if invalid_fares > 0:
            raise RuntimeError(f"Found {invalid_fares} non-positive fares in route_stops!")

        valid_fares = cur.execute("SELECT COUNT(*) FROM route_stops WHERE fare IS NOT NULL;").fetchone()[0]
        if valid_fares < 10000:
            raise RuntimeError(f"Unexpectedly few section fares populated: {valid_fares}")

        print(f"[build_bundled_index] Verified OK: quick_check=ok journal=delete stops={stops_n} routes={routes_n} fares={valid_fares} indexes={len(actual_indexes)}")
    finally:
        con.close()


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("TransitApp/Resources/bus_index.sqlite")
    payload = download_json()
    build_sqlite(payload, out)


if __name__ == "__main__":
    main()
