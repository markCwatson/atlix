#!/usr/bin/env python3
"""
Build per-region public land vector tile packs (PMTiles) for the Atlix land
overlay. Phase 1: United States from USGS PAD-US 4.1 (public domain).

Each region becomes one small `.pmtiles` file (layer `public_land`, same
`manager` categories the Nova Scotia overlay uses) plus an `index.json`
manifest. The app downloads only the regions the user picks from a static
URL (`LAND_PACKS_BASE_URL`) and serves them to Mapbox from an on-device
localhost tile server, so no Mapbox tileset upload or paid service is needed.

Data source (public domain, US Government work; cite USGS GAP):
  USGS Gap Analysis Project (GAP), 2024, Protected Areas Database of the
  United States (PAD-US) 4.1: U.S. Geological Survey data release,
  https://doi.org/10.5066/P96WBCHS
  Layer used: PADUS4_1Fee (fee ownership, no overlaps).

Input options (pick one):
  --gdb PADUS4_1Geodatabase.zip|.gdb
        Official USGS download from ScienceBase item 652d4fc5d34e44db0e2ee45e
        (browser-only download). Needs GDAL `ogr2ogr`.
  (default) the GeoParquet mirror of the same USGS 4.1 Fee layer on Source
        Cooperative (cboettig/padus, public domain), auto-downloaded:
        https://data.source.coop/cboettig/padus/padus-4-1/fee.parquet

Requirements:
  pip install -r tools/land_requirements.txt   (pyarrow, shapely, requests)
  brew install tippecanoe   (or apt install tippecanoe)

Usage:
  python tools/build_land_tiles.py                      # all US states
  python tools/build_land_tiles.py --states CO MT       # subset
  python tools/build_land_tiles.py --gdb ~/Downloads/PADUS4_1Geodatabase.zip

Output (git-ignored):
  tools/land_data/packs/us-CO.pmtiles ...
  tools/land_data/packs/index.json
Upload the whole packs/ folder to any static host (Cloudflare R2 public
bucket, GitHub Release assets, ...) and set LAND_PACKS_BASE_URL to it.
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import shutil
import struct
import subprocess
import sys
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
LAND_DIR = TOOLS_DIR / "land_data"
RAW_DIR = LAND_DIR / "raw"
WORK_DIR = LAND_DIR / "processed" / "us"
OUT_DIR = LAND_DIR / "packs"

PADUS_PARQUET_URL = "https://data.source.coop/cboettig/padus/padus-4-1/fee.parquet"
PADUS_FEE_LAYER = "PADUS4_1Fee"
SOURCE_LABEL = "USGS PAD-US 4.1 (Fee), public domain"
LAYER_NAME = "public_land"  # must match _sourceLayerName in _land_overlay.dart
MIN_ZOOM = 4
MAX_ZOOM = 12  # Mapbox overzooms beyond this

STATE_NAMES = {
    "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas",
    "CA": "California", "CO": "Colorado", "CT": "Connecticut", "DE": "Delaware",
    "DC": "District of Columbia", "FL": "Florida", "GA": "Georgia", "HI": "Hawaii",
    "ID": "Idaho", "IL": "Illinois", "IN": "Indiana", "IA": "Iowa", "KS": "Kansas",
    "KY": "Kentucky", "LA": "Louisiana", "ME": "Maine", "MD": "Maryland",
    "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota",
    "MS": "Mississippi", "MO": "Missouri", "MT": "Montana", "NE": "Nebraska",
    "NV": "Nevada", "NH": "New Hampshire", "NJ": "New Jersey",
    "NM": "New Mexico", "NY": "New York", "NC": "North Carolina",
    "ND": "North Dakota", "OH": "Ohio", "OK": "Oklahoma", "OR": "Oregon",
    "PA": "Pennsylvania", "RI": "Rhode Island", "SC": "South Carolina",
    "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas", "UT": "Utah",
    "VT": "Vermont", "VA": "Virginia", "WA": "Washington",
    "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming",
}

# PAD-US manager / owner codes -> overlay `manager` category.
# Categories shared with the NS overlay: wildlife_mgmt, military, conservation.
CODE_TO_CATEGORY = {
    "BLM": "blm",
    "USFS": "usfs",
    "NPS": "nps",
    "FWS": "wildlife_mgmt",
    "SFW": "wildlife_mgmt",
    "DOD": "military",
    "SPR": "state_park",
    "SLB": "state_land", "SDNR": "state_land", "SDC": "state_land",
    "SDOL": "state_land", "OTHS": "state_land",
    "USACE": "other_federal", "USBR": "other_federal", "TVA": "other_federal",
    "DOE": "other_federal", "ARS": "other_federal", "NRCS": "other_federal",
    "OTHF": "other_federal", "NOAA": "other_federal", "BIA": None,
    "CITY": "local", "CNTY": "local", "REG": "local", "RWD": "local",
    "UNKL": "local", "JNT": "local",
    "NGO": "conservation",
    "PVT": None, "TRIB": None, "UNK": None,
}
TYPE_TO_CATEGORY = {  # fallback on Mang_Type / Own_Type
    "FED": "other_federal", "STAT": "state_land", "LOC": "local",
    "DIST": "local", "JNT": "local", "NGO": "conservation", "TERR": "state_land",
}
# Closed (Pub_Access = XA) local/NGO land is effectively private to a hunter.
DROP_IF_CLOSED = {"local", "conservation"}


def categorize(row: dict) -> str | None:
    if row.get("Des_Tp") == "MIL":
        return "military"
    for code in (row.get("Mang_Name"), row.get("Own_Name")):
        if code in CODE_TO_CATEGORY and CODE_TO_CATEGORY[code] is not None:
            cat = CODE_TO_CATEGORY[code]
            if cat == "state_land" and row.get("Des_Tp") == "SP":
                return "state_park"
            return cat
        if code in ("PVT", "TRIB", "BIA"):
            return None
    for t in (row.get("Mang_Type"), row.get("Own_Type")):
        if t in TYPE_TO_CATEGORY:
            return TYPE_TO_CATEGORY[t]
    return None


FIELDS = ["Mang_Type", "Mang_Name", "Own_Type", "Own_Name", "Des_Tp",
          "Unit_Nm", "Pub_Access", "State_Nm"]


def norm_props(row: dict) -> dict | None:
    cat = categorize(row)
    if cat is None:
        return None
    access = row.get("Pub_Access") or "UK"
    if access == "XA" and cat in DROP_IF_CLOSED:
        return None
    return {
        "manager": cat,
        "agency": row.get("Mang_Name") or row.get("Own_Name") or "UNK",
        "designation": row.get("Des_Tp") or "",
        "name": (row.get("Unit_Nm") or "").strip()[:80],
        "access": access,  # OA open, RA restricted, XA closed, UK unknown
        "country": "US",
    }


# ─── Readers ────────────────────────────────────────────────────────────
def iter_parquet(path: Path, states: set[str]):
    import pyarrow.parquet as pq
    import shapely

    pf = pq.ParquetFile(path)
    for rg in range(pf.metadata.num_row_groups):
        tbl = pf.read_row_group(rg, columns=FIELDS + ["SHAPE"])
        cols = {f: tbl[f].to_pylist() for f in FIELDS}
        wkb = tbl["SHAPE"].to_pylist()
        keep = [i for i, s in enumerate(cols["State_Nm"]) if s in states]
        if not keep:
            continue
        geoms = shapely.from_wkb([wkb[i] for i in keep], on_invalid="ignore")
        for j, i in enumerate(keep):
            g = geoms[j]
            if g is None or g.is_empty:
                continue
            row = {f: cols[f][i] for f in FIELDS}
            yield row, g


def iter_gdb(path: Path, states: set[str]):
    import shapely

    if shutil.which("ogr2ogr") is None:
        sys.exit("--gdb needs GDAL (ogr2ogr). brew install gdal")
    src = f"/vsizip/{path}" if path.suffix == ".zip" else str(path)
    if path.suffix == ".zip":
        # find the .gdb folder inside the zip
        out = subprocess.run(["ogrinfo", "-ro", "-so", "-q", src],
                             capture_output=True, text=True)
        if PADUS_FEE_LAYER not in out.stdout:
            src = f"/vsizip/{path}/PADUS4_1Geodatabase.gdb"
    tmp = RAW_DIR / "padus_fee_4326.geojsonl"
    if not tmp.exists():
        print(f"  ogr2ogr {PADUS_FEE_LAYER} -> {tmp} (one-off, slow)")
        subprocess.run(["ogr2ogr", "-f", "GeoJSONSeq", str(tmp), src,
                        PADUS_FEE_LAYER, "-t_srs", "EPSG:4326",
                        "-nlt", "CONVERT_TO_LINEAR", "-select", ",".join(FIELDS)],
                       check=True)
    with tmp.open() as fh:
        for line in fh:
            f = json.loads(line)
            row = f["properties"]
            if row.get("State_Nm") not in states or not f.get("geometry"):
                continue
            yield row, shapely.geometry.shape(f["geometry"])


def polygons_only(g):
    import shapely
    if g.geom_type in ("Polygon", "MultiPolygon"):
        return g
    if g.geom_type == "GeometryCollection":
        polys = [p for p in g.geoms if p.geom_type in ("Polygon", "MultiPolygon")]
        return shapely.union_all(polys) if polys else None
    return None


# ─── PMTiles header (for the manifest) ──────────────────────────────────
def pmtiles_header(path: Path) -> dict:
    with path.open("rb") as fh:
        b = fh.read(127)
    if b[:7] != b"PMTiles" or b[7] != 3:
        raise ValueError(f"{path} is not PMTiles v3")
    minz, maxz = b[100], b[101]
    w, s, e, n = struct.unpack_from("<iiii", b, 102)
    return {"minzoom": minz, "maxzoom": maxz,
            "bounds": [round(w / 1e7, 5), round(s / 1e7, 5),
                       round(e / 1e7, 5), round(n / 1e7, 5)]}


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--states", nargs="*", help="USPS codes (default: 50 states + DC)")
    ap.add_argument("--gdb", type=Path, help="official PADUS4_1Geodatabase.zip/.gdb")
    ap.add_argument("--parquet", type=Path, help="local PAD-US Fee GeoParquet")
    ap.add_argument("--out", type=Path, default=OUT_DIR)
    ap.add_argument("--keep-geojson", action="store_true")
    args = ap.parse_args()

    if shutil.which("tippecanoe") is None:
        sys.exit("tippecanoe not found (brew install tippecanoe)")
    states = {s.upper() for s in (args.states or STATE_NAMES)}
    bad = states - STATE_NAMES.keys()
    if bad:
        sys.exit(f"Unknown state codes: {sorted(bad)}")

    for d in (RAW_DIR, WORK_DIR, args.out):
        d.mkdir(parents=True, exist_ok=True)

    if args.gdb:
        rows = iter_gdb(args.gdb.expanduser(), states)
        source_file = args.gdb.name
    else:
        pq_path = args.parquet or RAW_DIR / "padus41_fee.parquet"
        if not pq_path.exists():
            import requests
            print(f"Downloading {PADUS_PARQUET_URL} (~1 GB) ...")
            with requests.get(PADUS_PARQUET_URL, stream=True, timeout=120) as r:
                r.raise_for_status()
                tmp = pq_path.with_suffix(".part")
                with tmp.open("wb") as fh:
                    for chunk in r.iter_content(1 << 20):
                        fh.write(chunk)
                tmp.rename(pq_path)
        rows = iter_parquet(pq_path, states)
        source_file = PADUS_PARQUET_URL

    import shapely
    # 1. Normalise -> one GeoJSONSeq per state
    print("Normalising PAD-US features ...")
    handles: dict[str, object] = {}
    counts: dict[str, int] = {}
    try:
        for row, g in rows:
            props = norm_props(row)
            if props is None:
                continue
            g = polygons_only(g)
            if g is None or g.is_empty:
                continue
            st = row["State_Nm"]
            fh = handles.get(st)
            if fh is None:
                fh = handles[st] = (WORK_DIR / f"us-{st}.geojsonl").open("w")
            feat = {"type": "Feature", "properties": props,
                    "geometry": json.loads(shapely.to_geojson(g))}
            fh.write(json.dumps(feat, separators=(",", ":")) + "\n")
            counts[st] = counts.get(st, 0) + 1
    finally:
        for fh in handles.values():
            fh.close()

    # 2. Tile each state with tippecanoe -> PMTiles
    regions = []
    manifest_path = args.out / "index.json"
    if manifest_path.exists():
        old = json.loads(manifest_path.read_text())
        regions = [r for r in old.get("regions", [])
                   if r["id"].removeprefix("us-") not in states]
    for st in sorted(states):
        src = WORK_DIR / f"us-{st}.geojsonl"
        if not src.exists():
            print(f"  {st}: no features, skipped")
            continue
        out = args.out / f"us-{st}.pmtiles"
        cmd = ["tippecanoe", "-o", str(out), "--force", "-q",
               "-l", LAYER_NAME, "-Z", str(MIN_ZOOM), "-z", str(MAX_ZOOM),
               "-n", f"Public land - {STATE_NAMES[st]}",
               "-A", "USGS PAD-US 4.1 (public domain)",
               "--read-parallel", "--detect-shared-borders",
               "--simplification=4", "--drop-densest-as-needed",
               "--coalesce-densest-as-needed", "--hilbert",
               str(src)]
        subprocess.run(cmd, check=True)
        hdr = pmtiles_header(out)
        size = out.stat().st_size
        regions.append({
            "id": f"us-{st}", "name": STATE_NAMES[st], "country": "US",
            "file": out.name, "bytes": size, "sha256": sha256(out),
            "features": counts.get(st, 0), **hdr,
        })
        print(f"  {st}: {counts.get(st, 0):>6} features -> {size / 1e6:6.1f} MB")
        if not args.keep_geojson:
            src.unlink()

    regions.sort(key=lambda r: (r["country"], r["name"]))
    manifest = {
        "version": 1,
        "generated": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "layer": LAYER_NAME,
        "attribution": "USGS Gap Analysis Project, PAD-US 4.1 (public domain)",
        "source": source_file,
        "regions": regions,
    }
    manifest_path.write_text(json.dumps(manifest, indent=1))
    total = sum(r["bytes"] for r in regions)
    print(f"Wrote {manifest_path} ({len(regions)} regions, {total / 1e6:.1f} MB total)")


if __name__ == "__main__":
    main()
