#!/usr/bin/env python3
"""Build offline trail & woods-track PMTiles packs for US and Canada.

Sources:
  - OpenStreetMap (Geofabrik per-province / per-state extracts), ODbL
    Attribution: © OpenStreetMap contributors
  - US Forest Service National Forest System Trails via USGS The National Map
    Transportation Layer 37 (US Federal Public Domain / CC0-1.0)
    Attribution: USDA Forest Service / USGS The National Map
  - Nova Scotia Topographic Road, Trail and Rail Lines (data.novascotia.ca
    a6gf-w68e), Open Government Licence - Nova Scotia
    Attribution: Province of Nova Scotia

Output (per region):
  <id>.pmtiles       PMTiles v3 vector tiles, layer `trails`, zoom 7-14
  <id>-names.json    Compact named-trail search index for offline search
  trails-index.json  Master pack index for Atlix TrailPackService

Usage:
  /workspace/atlix-layers-data/venv/bin/python tools/build_trail_tiles.py --regions ca-ns us-me
  /workspace/atlix-layers-data/venv/bin/python tools/build_trail_tiles.py --out /workspace/atlix-layers-data/trails/out
"""

from __future__ import annotations

import argparse
import concurrent.futures
import datetime as dt
import hashlib
import json
import time
import math
import os
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

import osmium

LAYER = "trails"
MIN_ZOOM = 7
MAX_ZOOM = 14
RELEASE_TAG = "trails-v1"
OSM_NOTICE = "© OpenStreetMap contributors (ODbL)"
USFS_NOTICE = "USDA Forest Service National Forest System Trails via USGS The National Map (Public Domain / CC0)"
NS_NOTICE = "Contains information licensed under the Open Government Licence – Nova Scotia (data.novascotia.ca a6gf-w68e)"

TRAIL_HIGHWAYS = {"path", "footway", "track", "bridleway", "cycleway"}
SKIP_FOOTWAYS = {"sidewalk", "crossing", "access_aisle", "traffic_island", "link"}
ROUTE_TYPES = {"hiking", "foot", "mtb", "bicycle", "horse"}

# (pack_id, display_name, geofabrik_path, approx_bbox [w,s,e,n] for USFS spatial query)
CA_REGIONS = [
    ("ca-ab", "Alberta Trails", "north-america/canada/alberta-latest.osm.pbf", None),
    ("ca-bc", "British Columbia Trails", "north-america/canada/british-columbia-latest.osm.pbf", None),
    ("ca-mb", "Manitoba Trails", "north-america/canada/manitoba-latest.osm.pbf", None),
    ("ca-nb", "New Brunswick Trails", "north-america/canada/new-brunswick-latest.osm.pbf", None),
    ("ca-nl", "Newfoundland and Labrador Trails", "north-america/canada/newfoundland-and-labrador-latest.osm.pbf", None),
    ("ca-ns", "Nova Scotia Trails", "north-america/canada/nova-scotia-latest.osm.pbf", None),
    ("ca-nt", "Northwest Territories Trails", "north-america/canada/northwest-territories-latest.osm.pbf", None),
    ("ca-nu", "Nunavut Trails", "north-america/canada/nunavut-latest.osm.pbf", None),
    ("ca-on", "Ontario Trails", "north-america/canada/ontario-latest.osm.pbf", None),
    ("ca-pe", "Prince Edward Island Trails", "north-america/canada/prince-edward-island-latest.osm.pbf", None),
    ("ca-qc", "Quebec Trails", "north-america/canada/quebec-latest.osm.pbf", None),
    ("ca-sk", "Saskatchewan Trails", "north-america/canada/saskatchewan-latest.osm.pbf", None),
    ("ca-yt", "Yukon Trails", "north-america/canada/yukon-latest.osm.pbf", None),
]

US_REGIONS = [
    ("us-al", "Alabama Trails", "north-america/us/alabama-latest.osm.pbf", [-88.47, 30.22, -84.89, 35.01]),
    ("us-ak", "Alaska Trails", "north-america/us/alaska-latest.osm.pbf", [-179.15, 51.21, -129.98, 71.39]),
    ("us-az", "Arizona Trails", "north-america/us/arizona-latest.osm.pbf", [-114.82, 31.33, -109.04, 37.00]),
    ("us-ar", "Arkansas Trails", "north-america/us/arkansas-latest.osm.pbf", [-94.62, 33.00, -89.64, 36.50]),
    ("us-ca", "California Trails", "north-america/us/california-latest.osm.pbf", [-124.48, 32.53, -114.13, 42.01]),
    ("us-co", "Colorado Trails", "north-america/us/colorado-latest.osm.pbf", [-109.06, 36.99, -102.04, 41.00]),
    ("us-ct", "Connecticut Trails", "north-america/us/connecticut-latest.osm.pbf", [-73.73, 40.98, -71.79, 42.05]),
    ("us-de", "Delaware Trails", "north-america/us/delaware-latest.osm.pbf", [-75.79, 38.45, -75.05, 39.84]),
    ("us-dc", "District of Columbia Trails", "north-america/us/district-of-columbia-latest.osm.pbf", [-77.12, 38.79, -76.91, 38.99]),
    ("us-fl", "Florida Trails", "north-america/us/florida-latest.osm.pbf", [-87.63, 24.52, -80.03, 31.00]),
    ("us-ga", "Georgia Trails", "north-america/us/georgia-latest.osm.pbf", [-85.61, 30.36, -80.84, 35.00]),
    ("us-hi", "Hawaii Trails", "north-america/us/hawaii-latest.osm.pbf", [-160.25, 18.91, -154.81, 22.24]),
    ("us-id", "Idaho Trails", "north-america/us/idaho-latest.osm.pbf", [-117.24, 41.99, -111.04, 49.00]),
    ("us-il", "Illinois Trails", "north-america/us/illinois-latest.osm.pbf", [-91.51, 36.97, -87.49, 42.51]),
    ("us-in", "Indiana Trails", "north-america/us/indiana-latest.osm.pbf", [-88.10, 37.77, -84.78, 41.76]),
    ("us-ia", "Iowa Trails", "north-america/us/iowa-latest.osm.pbf", [-96.64, 40.38, -90.14, 43.50]),
    ("us-ks", "Kansas Trails", "north-america/us/kansas-latest.osm.pbf", [-102.05, 36.99, -94.59, 40.00]),
    ("us-ky", "Kentucky Trails", "north-america/us/kentucky-latest.osm.pbf", [-89.57, 36.50, -81.96, 39.15]),
    ("us-la", "Louisiana Trails", "north-america/us/louisiana-latest.osm.pbf", [-94.04, 28.93, -88.82, 33.02]),
    ("us-me", "Maine Trails", "north-america/us/maine-latest.osm.pbf", [-71.08, 43.06, -66.95, 47.46]),
    ("us-md", "Maryland Trails", "north-america/us/maryland-latest.osm.pbf", [-79.49, 37.91, -75.05, 39.72]),
    ("us-ma", "Massachusetts Trails", "north-america/us/massachusetts-latest.osm.pbf", [-73.51, 41.24, -69.93, 42.89]),
    ("us-mi", "Michigan Trails", "north-america/us/michigan-latest.osm.pbf", [-90.42, 41.70, -82.41, 48.24]),
    ("us-mn", "Minnesota Trails", "north-america/us/minnesota-latest.osm.pbf", [-97.24, 43.50, -89.49, 49.38]),
    ("us-ms", "Mississippi Trails", "north-america/us/mississippi-latest.osm.pbf", [-91.66, 30.17, -88.10, 35.00]),
    ("us-mo", "Missouri Trails", "north-america/us/missouri-latest.osm.pbf", [-95.77, 35.99, -89.10, 40.61]),
    ("us-mt", "Montana Trails", "north-america/us/montana-latest.osm.pbf", [-116.05, 44.36, -104.04, 49.00]),
    ("us-ne", "Nebraska Trails", "north-america/us/nebraska-latest.osm.pbf", [-104.05, 40.00, -95.31, 43.00]),
    ("us-nv", "Nevada Trails", "north-america/us/nevada-latest.osm.pbf", [-120.01, 35.00, -114.04, 42.00]),
    ("us-nh", "New Hampshire Trails", "north-america/us/new-hampshire-latest.osm.pbf", [-72.56, 42.70, -70.61, 45.31]),
    ("us-nj", "New Jersey Trails", "north-america/us/new-jersey-latest.osm.pbf", [-75.56, 38.93, -73.89, 41.36]),
    ("us-nm", "New Mexico Trails", "north-america/us/new-mexico-latest.osm.pbf", [-109.05, 31.33, -103.00, 37.00]),
    ("us-ny", "New York Trails", "north-america/us/new-york-latest.osm.pbf", [-79.76, 40.50, -71.86, 45.02]),
    ("us-nc", "North Carolina Trails", "north-america/us/north-carolina-latest.osm.pbf", [-84.32, 33.84, -75.46, 36.59]),
    ("us-nd", "North Dakota Trails", "north-america/us/north-dakota-latest.osm.pbf", [-104.05, 45.94, -96.55, 49.00]),
    ("us-oh", "Ohio Trails", "north-america/us/ohio-latest.osm.pbf", [-84.82, 38.40, -80.52, 41.98]),
    ("us-ok", "Oklahoma Trails", "north-america/us/oklahoma-latest.osm.pbf", [-103.00, 33.62, -94.43, 37.00]),
    ("us-or", "Oregon Trails", "north-america/us/oregon-latest.osm.pbf", [-124.57, 41.99, -116.46, 46.29]),
    ("us-pa", "Pennsylvania Trails", "north-america/us/pennsylvania-latest.osm.pbf", [-80.52, 39.72, -74.69, 42.27]),
    ("us-ri", "Rhode Island Trails", "north-america/us/rhode-island-latest.osm.pbf", [-71.86, 41.15, -71.12, 42.02]),
    ("us-sc", "South Carolina Trails", "north-america/us/south-carolina-latest.osm.pbf", [-83.35, 32.03, -78.54, 35.22]),
    ("us-sd", "South Dakota Trails", "north-america/us/south-dakota-latest.osm.pbf", [-104.06, 42.48, -96.44, 45.95]),
    ("us-tn", "Tennessee Trails", "north-america/us/tennessee-latest.osm.pbf", [-90.31, 34.98, -81.65, 36.68]),
    ("us-tx", "Texas Trails", "north-america/us/texas-latest.osm.pbf", [-106.65, 25.84, -93.51, 36.50]),
    ("us-ut", "Utah Trails", "north-america/us/utah-latest.osm.pbf", [-114.05, 37.00, -109.04, 42.00]),
    ("us-vt", "Vermont Trails", "north-america/us/vermont-latest.osm.pbf", [-73.44, 42.73, -71.46, 45.02]),
    ("us-va", "Virginia Trails", "north-america/us/virginia-latest.osm.pbf", [-83.68, 36.54, -75.24, 39.47]),
    ("us-wa", "Washington Trails", "north-america/us/washington-latest.osm.pbf", [-124.76, 45.54, -116.92, 49.00]),
    ("us-wv", "West Virginia Trails", "north-america/us/west-virginia-latest.osm.pbf", [-82.64, 37.20, -77.72, 40.64]),
    ("us-wi", "Wisconsin Trails", "north-america/us/wisconsin-latest.osm.pbf", [-92.89, 42.49, -86.25, 47.08]),
    ("us-wy", "Wyoming Trails", "north-america/us/wyoming-latest.osm.pbf", [-111.06, 40.99, -104.05, 45.01]),
]

ALL_REGIONS = {r[0]: r for r in (CA_REGIONS + US_REGIONS)}


def log(msg: str) -> None:
    print(f"[trails] {msg}", flush=True)


def haversine_m(lon1: float, lat1: float, lon2: float, lat2: float) -> float:
    r = 6371000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(min(1.0, math.sqrt(a)))


def line_length_m(coords: list[list[float]]) -> float:
    total = 0.0
    for i in range(1, len(coords)):
        total += haversine_m(coords[i - 1][0], coords[i - 1][1], coords[i][0], coords[i][1])
    return total


class RouteRelationCollector(osmium.SimpleHandler):
    def __init__(self) -> None:
        super().__init__()
        self.way_route: dict[int, tuple[str, str]] = {}

    def relation(self, r: osmium.osm.Relation) -> None:
        rt = r.tags.get("route")
        if rt not in ROUTE_TYPES:
            return
        name = (r.tags.get("name") or "").strip()
        ref = (r.tags.get("ref") or "").strip()
        if not name and not ref:
            return
        for m in r.members:
            if m.type == "w" and m.ref not in self.way_route:
                self.way_route[m.ref] = (name, ref)


class TrailWayExtractor(osmium.SimpleHandler):
    def __init__(self, out_fp, way_route: dict[int, tuple[str, str]], named_agg: dict) -> None:
        super().__init__()
        self.out_fp = out_fp
        self.way_route = way_route
        self.named_agg = named_agg
        self.count = 0
        self.bbox = [180.0, 90.0, -180.0, -90.0]

    def way(self, w: osmium.osm.Way) -> None:
        hw = w.tags.get("highway")
        if hw not in TRAIL_HIGHWAYS:
            return
        if hw == "footway" and w.tags.get("footway") in SKIP_FOOTWAYS:
            return
        if w.tags.get("area") == "yes":
            return
        coords = []
        for n in w.nodes:
            if n.location.valid():
                lon, lat = round(n.location.lon, 6), round(n.location.lat, 6)
                coords.append([lon, lat])
                if lon < self.bbox[0]:
                    self.bbox[0] = lon
                if lat < self.bbox[1]:
                    self.bbox[1] = lat
                if lon > self.bbox[2]:
                    self.bbox[2] = lon
                if lat > self.bbox[3]:
                    self.bbox[3] = lat
        if len(coords) < 2:
            return
        length = int(round(line_length_m(coords)))
        if length < 5:
            return
        rel = self.way_route.get(w.id)
        name = (w.tags.get("name") or (rel[0] if rel else "") or "").strip()
        ref = (w.tags.get("ref") or (rel[1] if rel else "") or "").strip()
        kind = "track" if hw == "track" else "trail"
        props: dict[str, object] = {
            "kind": kind,
            "highway": hw,
            "length_m": length,
            "source": "osm",
        }
        if name:
            props["name"] = name
        if ref:
            props["ref"] = ref
        surface = (w.tags.get("surface") or "").strip()
        if surface:
            props["surface"] = surface
        feat = {
            "type": "Feature",
            "properties": props,
            "geometry": {"type": "LineString", "coordinates": coords},
        }
        self.out_fp.write(json.dumps(feat, ensure_ascii=False, separators=(",", ":")) + "\n")
        self.count += 1
        if name:
            record_named(self.named_agg, name, kind, "osm", ref, length, coords)


def record_named(agg: dict, name: str, kind: str, source: str, ref: str, length: int, coords: list) -> None:
    key = (name.lower(), source)
    mid = coords[len(coords) // 2]
    entry = agg.get(key)
    if entry is None:
        agg[key] = {
            "n": name,
            "t": kind,
            "s": source,
            "r": ref,
            "m": length,
            "lat": round(mid[1], 5),
            "lon": round(mid[0], 5),
        }
    else:
        entry["m"] += length
        if not entry["r"] and ref:
            entry["r"] = ref


def download_file(url: str, dest: Path, attempts: int = 6) -> None:
    """Download `url` to `dest`, retrying on stalls or truncated transfers.

    Geofabrik's proxy sometimes drops a connection mid-transfer, which would
    otherwise leave a truncated PBF that osmium rejects with "unexpected EOF".
    The body length is compared against Content-Length and the download is
    retried (from scratch) when it does not match.
    """
    part = dest.with_suffix(dest.suffix + ".part")
    last: Exception | None = None
    for attempt in range(1, attempts + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "AtlixTrailBuilder/1.0"})
            with urllib.request.urlopen(req, timeout=60) as resp, part.open("wb") as out:
                expected = int(resp.headers.get("Content-Length") or 0)
                got = 0
                while True:
                    chunk = resp.read(1024 * 256)
                    if not chunk:
                        break
                    out.write(chunk)
                    got += len(chunk)
            if expected and got != expected:
                raise IOError(f"truncated download: {got} of {expected} bytes")
            part.rename(dest)
            return
        except Exception as e:  # noqa: BLE001 - retry any network failure
            last = e
            log(f"  download attempt {attempt}/{attempts} failed: {e}")
            part.unlink(missing_ok=True)
            time.sleep(min(60, 5 * attempt))
    raise last  # type: ignore[misc]


def append_ns_socrata(out_fp, named_agg: dict, bbox: list[float]) -> int:
    """Append Nova Scotia topographic trails & tracks (OGL-NS)."""
    codes = "('RRRDTR50','RRBRTR50','RRRDTR55','RRRDTK50','RRBRTK50','RRRDTK55')"
    base = "https://data.novascotia.ca/resource/a6gf-w68e.geojson"
    offset = 0
    limit = 25000
    added = 0
    while True:
        q = urllib.parse.urlencode({
            "$where": f"feat_code in {codes}",
            "$limit": str(limit),
            "$offset": str(offset),
        })
        url = f"{base}?{q}"
        req = urllib.request.Request(url, headers={"User-Agent": "AtlixTrailBuilder/1.0"})
        with urllib.request.urlopen(req, timeout=90) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        feats = data.get("features") or []
        if not feats:
            break
        for f in feats:
            geom = f.get("geometry")
            if not geom:
                continue
            code = (f.get("properties") or {}).get("feat_code", "")
            is_trail = "TR" in code
            kind = "trail" if is_trail else "track"
            hw = "ns_trail" if is_trail else "ns_track"
            lines = []
            if geom["type"] == "LineString":
                lines = [geom["coordinates"]]
            elif geom["type"] == "MultiLineString":
                lines = geom["coordinates"]
            for raw_coords in lines:
                coords = [[round(c[0], 6), round(c[1], 6)] for c in raw_coords if len(c) >= 2]
                if len(coords) < 2:
                    continue
                length = int(round(line_length_m(coords)))
                if length < 5:
                    continue
                for lon, lat in coords:
                    if lon < bbox[0]: bbox[0] = lon
                    if lat < bbox[1]: bbox[1] = lat
                    if lon > bbox[2]: bbox[2] = lon
                    if lat > bbox[3]: bbox[3] = lat
                feat = {
                    "type": "Feature",
                    "properties": {
                        "kind": kind,
                        "highway": hw,
                        "length_m": length,
                        "source": "ns",
                    },
                    "geometry": {"type": "LineString", "coordinates": coords},
                }
                out_fp.write(json.dumps(feat, ensure_ascii=False, separators=(",", ":")) + "\n")
                added += 1
        if len(feats) < limit:
            break
        offset += limit
    log(f"ca-ns: appended {added} NS topographic trails/tracks")
    return added


def append_usfs_tnm(out_fp, named_agg: dict, state_bbox: list[float], bbox: list[float], pid: str) -> int:
    """Append USFS National Forest trails in state_bbox from USGS TNM Layer 37."""
    base = "https://carto.nationalmap.gov/arcgis/rest/services/transportation/MapServer/37/query"
    offset = 0
    # Large pages make the service return HTTP 500 for some states (New Mexico
    # and Texas fail at 2000 records, Texas also at 1000); 500-record pages work.
    page = 500
    added = 0
    geom_str = ",".join(str(x) for x in state_bbox)
    while True:
        q = urllib.parse.urlencode({
            "where": "sourceoriginator LIKE '%Forest Service%'",
            "geometry": geom_str,
            "geometryType": "esriGeometryEnvelope",
            "inSR": "4326",
            "spatialRel": "esriSpatialRelIntersects",
            "outFields": "name,trailnumber,trailsurface",
            "outSR": "4326",
            "resultOffset": str(offset),
            "resultRecordCount": str(page),
            "f": "geojson",
        })
        url = f"{base}?{q}"
        req = urllib.request.Request(url, headers={"User-Agent": "AtlixTrailBuilder/1.0"})
        data = None
        last_err: Exception | None = None
        # Retry each page: a transient timeout or HTTP 500 used to silently end
        # the loop, leaving the pack without (or with only part of) its USFS trails.
        for attempt in range(1, 6):
            try:
                with urllib.request.urlopen(req, timeout=60) as resp:
                    data = json.loads(resp.read().decode("utf-8"))
                if isinstance(data, dict) and "error" in data:
                    raise IOError(f"ArcGIS error: {data['error']}")
                last_err = None
                break
            except Exception as e:  # noqa: BLE001
                last_err = e
                data = None
                log(f"{pid}: USFS TNM query at offset {offset} attempt {attempt}/5 failed: {e}")
                time.sleep(min(60, 5 * attempt))
        if last_err is not None:
            raise IOError(f"USFS TNM query failed at offset {offset}: {last_err}")
        feats = data.get("features") or []
        if not feats:
            break
        for f in feats:
            geom = f.get("geometry")
            if not geom:
                continue
            p = f.get("properties") or {}
            name = (p.get("name") or "").strip()
            if name in ("-", "None", "null"):
                name = ""
            ref = (p.get("trailnumber") or "").strip()
            if ref in ("-", "None", "null"):
                ref = ""
            surf = (p.get("trailsurface") or "").strip()
            lines = []
            if geom["type"] == "LineString":
                lines = [geom["coordinates"]]
            elif geom["type"] == "MultiLineString":
                lines = geom["coordinates"]
            for raw_coords in lines:
                coords = [[round(c[0], 6), round(c[1], 6)] for c in raw_coords if len(c) >= 2]
                if len(coords) < 2:
                    continue
                length = int(round(line_length_m(coords)))
                if length < 5:
                    continue
                for lon, lat in coords:
                    if lon < bbox[0]: bbox[0] = lon
                    if lat < bbox[1]: bbox[1] = lat
                    if lon > bbox[2]: bbox[2] = lon
                    if lat > bbox[3]: bbox[3] = lat
                props: dict[str, object] = {
                    "kind": "trail",
                    "highway": "usfs_trail",
                    "length_m": length,
                    "source": "usfs",
                }
                if name:
                    props["name"] = name
                if ref:
                    props["ref"] = ref
                if surf:
                    props["surface"] = surf
                feat = {
                    "type": "Feature",
                    "properties": props,
                    "geometry": {"type": "LineString", "coordinates": coords},
                }
                out_fp.write(json.dumps(feat, ensure_ascii=False, separators=(",", ":")) + "\n")
                added += 1
                if name:
                    record_named(named_agg, name, "trail", "usfs", ref, length, coords)
        exceeded = bool((data.get("properties") or {}).get("exceededTransferLimit"))
        if len(feats) < page and not exceeded:
            break
        # Advance by what the server actually returned, in case it caps pages.
        offset += len(feats)
    if added:
        log(f"{pid}: appended {added} USFS trails")
    return added


def build_one(region_tuple: tuple, out_dir: Path, work_dir: Path, skip_existing: bool) -> dict | None:
    pid, title, geo_path, usfs_bbox = region_tuple
    out_pm = out_dir / f"{pid}.pmtiles"
    out_names = out_dir / f"{pid}-names.json"
    meta_file = out_dir / f"{pid}.meta.json"
    if skip_existing and out_pm.exists() and out_names.exists() and meta_file.exists():
        log(f"{pid}: skipping existing")
        return json.loads(meta_file.read_text())

    pbf = work_dir / f"{pid}.osm.pbf"
    geojsons = work_dir / f"{pid}.geojsons"
    url = f"https://download.geofabrik.de/{geo_path}"
    try:
        log(f"{pid}: downloading {geo_path}")
        download_file(url, pbf)
        rel_handler = RouteRelationCollector()
        rel_handler.apply_file(str(pbf))
        named_agg: dict = {}
        with geojsons.open("w", encoding="utf-8") as fp:
            way_handler = TrailWayExtractor(fp, rel_handler.way_route, named_agg)
            way_handler.apply_file(str(pbf), locations=True)
            total = way_handler.count
            bbox = way_handler.bbox
            usfs_count = 0
            ns_count = 0
            if pid == "ca-ns":
                ns_count = append_ns_socrata(fp, named_agg, bbox)
                total += ns_count
            elif usfs_bbox is not None:
                usfs_count = append_usfs_tnm(fp, named_agg, usfs_bbox, bbox, pid)
                total += usfs_count
        pbf.unlink(missing_ok=True)
        if total == 0:
            log(f"{pid}: no trails found, skipped")
            geojsons.unlink(missing_ok=True)
            return None

        sources = ["OpenStreetMap"]
        notices = [OSM_NOTICE]
        licenses = ["ODbL 1.0"]
        if usfs_count > 0:
            sources.append("USDA Forest Service (USGS TNM)")
            notices.append(USFS_NOTICE)
            licenses.append("Public Domain / CC0")
        if ns_count > 0:
            sources.append("Province of Nova Scotia")
            notices.append(NS_NOTICE)
            licenses.append("OGL-Nova Scotia")

        subprocess.run([
            "tippecanoe", "-o", str(out_pm), "--force", "-q",
            "-l", LAYER, "-Z", str(MIN_ZOOM), "-z", str(MAX_ZOOM),
            "--drop-densest-as-needed", "--extend-zooms-if-still-dropping",
            "-n", title, "-A", "; ".join(notices)[:200],
            str(geojsons),
        ], check=True)
        geojsons.unlink(missing_ok=True)

        named_list = sorted(named_agg.values(), key=lambda x: x["n"].lower())
        out_names.write_text(json.dumps(named_list, ensure_ascii=False, separators=(",", ":")))

        sha = hashlib.sha256(out_pm.read_bytes()).hexdigest()
        names_sha = hashlib.sha256(out_names.read_bytes()).hexdigest()
        meta = {
            "id": pid,
            "region": pid,
            "name": title,
            "file": out_pm.name,
            "names_file": out_names.name,
            "size": out_pm.stat().st_size,
            "names_size": out_names.stat().st_size,
            "sha256": sha,
            "names_sha256": names_sha,
            "bounds": [round(x, 5) for x in bbox],
            "trails": total,
            "named_trails": len(named_list),
            "source": " + ".join(sources),
            "license": " / ".join(licenses),
            "notice": "; ".join(notices),
        }
        meta_file.write_text(json.dumps(meta, indent=1))
        log(f"{pid}: {total} segments, {len(named_list)} named, {out_pm.stat().st_size / 1e6:.2f} MB")
        return meta
    except Exception as e:
        log(f"{pid}: FAILED: {e}")
        pbf.unlink(missing_ok=True)
        geojsons.unlink(missing_ok=True)
        return None


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--regions", nargs="*", help="Pack ids (e.g. ca-ns us-me). Default: all CA + US.")
    ap.add_argument("--out", default="tools/land_data/trails", help="Output directory")
    ap.add_argument("--work", default="/workspace/atlix-layers-data/trails/work", help="Scratch directory")
    ap.add_argument("--workers", type=int, default=3, help="Parallel workers")
    ap.add_argument("--skip-existing", action="store_true", help="Skip already built packs")
    args = ap.parse_args()

    out_dir = Path(args.out)
    work_dir = Path(args.work)
    out_dir.mkdir(parents=True, exist_ok=True)
    work_dir.mkdir(parents=True, exist_ok=True)

    if args.regions:
        targets = [ALL_REGIONS[r.lower()] for r in args.regions if r.lower() in ALL_REGIONS]
    else:
        targets = list(ALL_REGIONS.values())

    packs = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.workers)) as ex:
        futs = [ex.submit(build_one, t, out_dir, work_dir, args.skip_existing) for t in targets]
        for fut in concurrent.futures.as_completed(futs):
            res = fut.result()
            if res:
                packs.append(res)

    packs.sort(key=lambda p: p["id"])
    index = {
        "version": 1,
        "release_tag": RELEASE_TAG,
        "source_layer": LAYER,
        "min_zoom": MIN_ZOOM,
        "max_zoom": MAX_ZOOM,
        "attribution": OSM_NOTICE,
        "generated": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "packs": packs,
    }
    idx_path = out_dir / "trails-index.json"
    idx_path.write_text(json.dumps(index, indent=1))
    log(f"Wrote {idx_path} with {len(packs)} packs")


if __name__ == "__main__":
    main()
