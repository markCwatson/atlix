#!/usr/bin/env python3
"""
Build offline PMTiles v3 private-property parcel packs for Atlix Outdoors.

Downloads verified open-data parcel datasets, normalizes attributes to a
compact schema, splits large jurisdictions into ~10-30 MB bounding-box chunks,
compiles each chunk into a PMTiles v3 vector tile archive (z12-z14, layer
parcels) via tippecanoe, and writes parcels-index.json.

Supported prototype jurisdictions:
  - us-vt : Vermont Statewide Standardized Parcel Data (VCGI, Open Data)
            Includes owner name, SPAN parcel ID, acreage, address, property type.
  - ca-nb : New Brunswick Digital Property Maps (GeoNB / Service New Brunswick,
            Open Government Licence - New Brunswick). Boundaries, PID, acreage,
            county (no owner names per Canadian privacy law).

Usage:
  python3 tools/build_parcel_tiles.py --out /tmp/parcel-build --regions us-vt ca-nb
  python3 tools/build_parcel_tiles.py --out /tmp/parcel-build --regions us-vt --release-tag parcels-v1

Requirements:
  - tippecanoe >= 2.17 (with native .pmtiles v3 output)
  - ogr2ogr (GDAL) for reading GeoPackage / FileGDB / Shapefile sources
  - Python 3.10+ (stdlib only - no extra pip packages required)
"""

from __future__ import annotations

import argparse
import concurrent.futures
import datetime as dt
import hashlib
import json
import math
import pathlib
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from typing import Any

SQM_PER_ACRE = 4046.8564224
DEFAULT_REPO = "markCwatson/atlix-land-data"
DEFAULT_TAG = "parcels-v1"

# Vermont VCGI ArcGIS Hub item for Statewide Standardized Parcel Polygons
VT_HUB_ITEM_ID = "09cf47e1cf82465e99164762a04f3ce6"
VT_HUB_DOWNLOAD_API = (
    f"https://hub.arcgis.com/api/download/v1/items/{VT_HUB_ITEM_ID}/geopackage"
    "?redirect=false&layers=0"
)

# New Brunswick GeoNB ArcGIS MapServer for Land Registry Parcels (OGL-NB)
NB_PARCELS_QUERY_URL = (
    "https://geonb.snb.ca/arcgis/rest/services/GeoNB_SNB_Parcels/MapServer/0/query"
)

USER_AGENT = "AtlixOutdoors-ParcelBuilder/1.0"


def log(msg: str) -> None:
    print(f"[parcels] {msg}", flush=True)


def http_get_json(url: str, timeout: int = 60, retries: int = 5) -> dict[str, Any]:
    last_err: Exception | None = None
    for attempt in range(retries):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except Exception as e:
            last_err = e
            if attempt + 1 < retries:
                time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"GET JSON failed for {url}: {last_err}")


def download_file(url: str, dest: pathlib.Path, timeout: int = 300) -> pathlib.Path:
    if dest.exists() and dest.stat().st_size > 0:
        log(f"Using cached download: {dest} ({dest.stat().st_size / 1e6:.1f} MB)")
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    log(f"Downloading {url} -> {dest}")
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp, open(tmp, "wb") as out:
        total = int(resp.headers.get("Content-Length") or 0)
        got = 0
        last_pct = -1
        while True:
            chunk = resp.read(1 << 20)
            if not chunk:
                break
            out.write(chunk)
            got += len(chunk)
            if total > 0:
                pct = int(got * 100 / total)
                if pct // 10 > last_pct // 10:
                    last_pct = pct
                    log(f"  {pct}% ({got / 1e6:.1f} / {total / 1e6:.1f} MB)")
    tmp.replace(dest)
    log(f"Downloaded {dest.name} ({dest.stat().st_size / 1e6:.1f} MB)")
    return dest


def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            b = f.read(1 << 20)
            if not b:
                break
            h.update(b)
    return h.hexdigest()


def clean_str(val: Any) -> str:
    if val is None:
        return ""
    return " ".join(str(val).strip().split())


def geom_bbox(geom: dict[str, Any]) -> tuple[float, float, float, float] | None:
    """Return (west, south, east, north) for a GeoJSON Polygon/MultiPolygon."""
    coords = geom.get("coordinates")
    if not coords:
        return None
    minx = miny = float("inf")
    maxx = maxy = float("-inf")

    def walk(node: Any) -> None:
        nonlocal minx, miny, maxx, maxy
        if isinstance(node, (list, tuple)) and node:
            if isinstance(node[0], (int, float)):
                x, y = float(node[0]), float(node[1])
                if x < minx:
                    minx = x
                if x > maxx:
                    maxx = x
                if y < miny:
                    miny = y
                if y > maxy:
                    maxy = y
            else:
                for child in node:
                    walk(child)

    walk(coords)
    if not math.isfinite(minx):
        return None
    return (minx, miny, maxx, maxy)


def run_tippecanoe(
    geojsonseq_path: pathlib.Path,
    pmtiles_path: pathlib.Path,
    name: str,
    description: str,
    attribution: str,
    min_zoom: int = 12,
    max_zoom: int = 14,
) -> None:
    pmtiles_path.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        "tippecanoe",
        "-o", str(pmtiles_path),
        "--force",
        "-l", "parcels",
        "-n", name,
        "-A", attribution,
        "-N", description,
        f"-Z{min_zoom}",
        f"-z{max_zoom}",
        "--read-parallel",
        "--detect-shared-borders",
        "--simplification=4",
        "--coalesce-densest-as-needed",
        "-M", "1000000",
        str(geojsonseq_path),
    ]
    log(f"Running tippecanoe -> {pmtiles_path.name}")
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(
            f"tippecanoe failed for {pmtiles_path.name} (rc={res.returncode}):\n"
            f"{res.stderr[-2000:]}"
        )
    if not pmtiles_path.exists() or pmtiles_path.stat().st_size < 127:
        raise RuntimeError(f"tippecanoe produced invalid output: {pmtiles_path}")
    with open(pmtiles_path, "rb") as f:
        magic = f.read(8)
    if magic[:7] != b"PMTiles" or magic[7] != 3:
        raise RuntimeError(f"Expected PMTiles v3 header, got {magic!r}")
    log(f"Built {pmtiles_path.name} ({pmtiles_path.stat().st_size / 1e6:.2f} MB)")


def make_pack_entry(
    *,
    pack_id: str,
    region: str,
    name: str,
    pmtiles_path: pathlib.Path,
    bounds: list[float],
    parcel_count: int,
    has_owner: bool,
    source: str,
    license_name: str,
    repo: str,
    release_tag: str,
) -> dict[str, Any]:
    file_name = pmtiles_path.name
    return {
        "id": pack_id,
        "region": region,
        "name": name,
        "file": file_name,
        "url": f"https://github.com/{repo}/releases/download/{release_tag}/{file_name}",
        "size": pmtiles_path.stat().st_size,
        "sha256": sha256_file(pmtiles_path),
        "bounds": [round(v, 5) for v in bounds],
        "parcels": parcel_count,
        "has_owner": has_owner,
        "source": source,
        "license": license_name,
    }


def build_vermont(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Download VCGI statewide parcels GeoPackage and split into North/South chunks."""
    source_name = "Vermont Center for Geographic Information (VCGI)"
    license_name = "Vermont Open Data (Public Domain)"
    attribution = "© Vermont Center for Geographic Information (VCGI)"

    gpkg_path = work_dir / "us-vt-parcels.gpkg"
    if not gpkg_path.exists():
        log("Resolving Vermont VCGI GeoPackage download URL...")
        meta = http_get_json(VT_HUB_DOWNLOAD_API)
        result_url = meta.get("resultUrl")
        if not result_url:
            raise RuntimeError(f"Unexpected VCGI download response: {meta}")
        download_file(result_url, gpkg_path)

    raw_seq = work_dir / "us-vt-raw.geojsonseq"
    if not raw_seq.exists():
        log("Converting Vermont GeoPackage -> WGS84 GeoJSONSeq via ogr2ogr...")
        cmd = [
            "ogr2ogr",
            "-f", "GeoJSONSeq",
            "-t_srs", "EPSG:4326",
            "-select", "SPAN,OWNER1,ACRESGL,PROPTYPE,E911ADDR,TNAME,DESCPROP",
            "-lco", "COORDINATE_PRECISION=6",
            str(raw_seq),
            str(gpkg_path),
        ]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"ogr2ogr failed for VT:\n{res.stderr[-2000:]}")

    split_lat = 43.90
    chunks = {
        "us-vt-north": {
            "name": "Vermont (North)",
            "path": work_dir / "us-vt-north.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        },
        "us-vt-south": {
            "name": "Vermont (South)",
            "path": work_dir / "us-vt-south.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        },
    }

    log("Normalizing and splitting Vermont parcels into North/South chunks...")
    with (
        open(raw_seq, "r", encoding="utf-8") as src,
        open(chunks["us-vt-north"]["path"], "w", encoding="utf-8") as f_north,
        open(chunks["us-vt-south"]["path"], "w", encoding="utf-8") as f_south,
    ):
        writers = {"us-vt-north": f_north, "us-vt-south": f_south}
        for line in src:
            line = line.strip().lstrip("\x1e")
            if not line:
                continue
            feat = json.loads(line)
            geom = feat.get("geometry")
            if not geom or geom.get("type") not in ("Polygon", "MultiPolygon"):
                continue
            bb = geom_bbox(geom)
            if bb is None:
                continue
            raw_p = feat.get("properties") or {}
            props: dict[str, Any] = {"region": "us-vt"}
            pid = clean_str(raw_p.get("SPAN"))
            if pid:
                props["pid"] = pid
            owner = clean_str(raw_p.get("OWNER1"))
            if owner:
                props["owner"] = owner
            acres = raw_p.get("ACRESGL")
            if isinstance(acres, (int, float)) and acres > 0:
                props["acres"] = round(float(acres), 2)
            ptype = clean_str(raw_p.get("PROPTYPE")) or clean_str(raw_p.get("DESCPROP"))
            if ptype:
                props["owner_type"] = ptype
            addr = clean_str(raw_p.get("E911ADDR"))
            town = clean_str(raw_p.get("TNAME"))
            if addr and town and town.lower() not in addr.lower():
                props["address"] = f"{addr}, {town}, VT"
            elif addr:
                props["address"] = addr
            if town:
                props["county"] = town

            mid_lat = (bb[1] + bb[3]) / 2.0
            cid = "us-vt-north" if mid_lat >= split_lat else "us-vt-south"
            c = chunks[cid]
            c["count"] += 1
            b = c["bbox"]
            b[0] = min(b[0], bb[0])
            b[1] = min(b[1], bb[1])
            b[2] = max(b[2], bb[2])
            b[3] = max(b[3], bb[3])
            out_feat = {"type": "Feature", "geometry": geom, "properties": props}
            writers[cid].write(json.dumps(out_feat, separators=(",", ":")) + "\n")

    entries = []
    for cid, c in chunks.items():
        log(f"  {cid}: {c['count']:,} parcels, bounds={c['bbox']}")
        pm_path = out_dir / f"{cid}.pmtiles"
        run_tippecanoe(
            c["path"],
            pm_path,
            name=f"Atlix Parcels - {c['name']}",
            description=f"Private property parcel boundaries for {c['name']}",
            attribution=attribution,
        )
        entries.append(
            make_pack_entry(
                pack_id=cid,
                region="us-vt",
                name=c["name"],
                pmtiles_path=pm_path,
                bounds=c["bbox"],
                parcel_count=c["count"],
                has_owner=True,
                source=source_name,
                license_name=license_name,
                repo=repo,
                release_tag=release_tag,
            )
        )
    return entries


def _fetch_nb_page(offset: int, page_size: int) -> list[dict[str, Any]]:
    params = urllib.parse.urlencode(
        {
            "where": "1=1",
            "outFields": "PID,COUNTY,Titles_Status,Shape_Area",
            "outSR": "4326",
            "geometryPrecision": "6",
            "resultOffset": str(offset),
            "resultRecordCount": str(page_size),
            "orderByFields": "OBJECTID ASC",
            "f": "geojson",
        }
    )
    data = http_get_json(f"{NB_PARCELS_QUERY_URL}?{params}", timeout=90, retries=5)
    return data.get("features") or []


def build_new_brunswick(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
    workers: int = 8,
) -> list[dict[str, Any]]:
    """Fetch GeoNB New Brunswick parcels (OGL-NB) and split into 4 regional chunks."""
    source_name = "GeoNB / Service New Brunswick"
    license_name = "Open Government Licence - New Brunswick"
    attribution = "© Service New Brunswick (GeoNB, Open Government Licence)"

    split_lon = -66.25
    split_lat = 46.50
    chunks = {
        "ca-nb-nw": {
            "name": "New Brunswick (Northwest)",
            "path": work_dir / "ca-nb-nw.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        },
        "ca-nb-ne": {
            "name": "New Brunswick (Northeast)",
            "path": work_dir / "ca-nb-ne.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        },
        "ca-nb-sw": {
            "name": "New Brunswick (Southwest)",
            "path": work_dir / "ca-nb-sw.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        },
        "ca-nb-se": {
            "name": "New Brunswick (Southeast)",
            "path": work_dir / "ca-nb-se.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        },
    }

    cache_marker = work_dir / "ca-nb-chunks.json"
    if cache_marker.exists():
        log("Using cached New Brunswick GeoJSONSeq chunks")
        saved = json.loads(cache_marker.read_text(encoding="utf-8"))
        for cid, meta in saved.items():
            chunks[cid]["count"] = meta["count"]
            chunks[cid]["bbox"] = meta["bbox"]
    else:
        count_resp = http_get_json(
            f"{NB_PARCELS_QUERY_URL}?where=1%3D1&returnCountOnly=true&f=json"
        )
        total = int(count_resp["count"])
        page_size = 2000
        offsets = list(range(0, total, page_size))
        log(
            f"Fetching {total:,} New Brunswick parcels from GeoNB "
            f"({len(offsets)} pages, {workers} workers)..."
        )

        writers = {
            cid: open(c["path"], "w", encoding="utf-8") for cid, c in chunks.items()
        }
        try:
            done_pages = 0
            with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
                batch_size = workers * 4
                for start in range(0, len(offsets), batch_size):
                    batch = offsets[start : start + batch_size]
                    futs = [ex.submit(_fetch_nb_page, off, page_size) for off in batch]
                    for fut in futs:
                        feats = fut.result()
                        for feat in feats:
                            geom = feat.get("geometry")
                            if not geom or geom.get("type") not in (
                                "Polygon",
                                "MultiPolygon",
                            ):
                                continue
                            bb = geom_bbox(geom)
                            if bb is None:
                                continue
                            raw_p = feat.get("properties") or {}
                            props: dict[str, Any] = {"region": "ca-nb"}
                            pid = clean_str(raw_p.get("PID"))
                            if pid:
                                props["pid"] = pid
                            area = raw_p.get("Shape_Area")
                            if isinstance(area, (int, float)) and area > 0:
                                props["acres"] = round(float(area) / SQM_PER_ACRE, 2)
                            county = clean_str(raw_p.get("COUNTY"))
                            if county:
                                props["county"] = f"{county} County"
                            tstat = clean_str(raw_p.get("Titles_Status"))
                            if tstat:
                                props["owner_type"] = f"Land Titles ({tstat})"

                            mid_lon = (bb[0] + bb[2]) / 2.0
                            mid_lat = (bb[1] + bb[3]) / 2.0
                            ns = "n" if mid_lat >= split_lat else "s"
                            ew = "w" if mid_lon < split_lon else "e"
                            cid = f"ca-nb-{ns}{ew}"
                            c = chunks[cid]
                            c["count"] += 1
                            b = c["bbox"]
                            b[0] = min(b[0], bb[0])
                            b[1] = min(b[1], bb[1])
                            b[2] = max(b[2], bb[2])
                            b[3] = max(b[3], bb[3])
                            out_feat = {
                                "type": "Feature",
                                "geometry": geom,
                                "properties": props,
                            }
                            writers[cid].write(
                                json.dumps(out_feat, separators=(",", ":")) + "\n"
                            )
                        done_pages += 1
                    if done_pages % 32 == 0 or done_pages == len(offsets):
                        got = sum(c["count"] for c in chunks.values())
                        log(f"  NB progress: {done_pages}/{len(offsets)} pages ({got:,} parcels)")
        finally:
            for w in writers.values():
                w.close()

        cache_marker.write_text(
            json.dumps(
                {cid: {"count": c["count"], "bbox": c["bbox"]} for cid, c in chunks.items()},
                indent=2,
            ),
            encoding="utf-8",
        )

    entries = []
    for cid, c in chunks.items():
        if c["count"] == 0:
            continue
        log(f"  {cid}: {c['count']:,} parcels, bounds={c['bbox']}")
        pm_path = out_dir / f"{cid}.pmtiles"
        run_tippecanoe(
            c["path"],
            pm_path,
            name=f"Atlix Parcels - {c['name']}",
            description=f"Private property parcel boundaries for {c['name']}",
            attribution=attribution,
        )
        entries.append(
            make_pack_entry(
                pack_id=cid,
                region="ca-nb",
                name=c["name"],
                pmtiles_path=pm_path,
                bounds=c["bbox"],
                parcel_count=c["count"],
                has_owner=False,
                source=source_name,
                license_name=license_name,
                repo=repo,
                release_tag=release_tag,
            )
        )
    return entries


BUILDERS = {
    "us-vt": build_vermont,
    "ca-nb": build_new_brunswick,
}


def main() -> int:
    parser = argparse.ArgumentParser(description="Build Atlix offline parcel PMTiles packs")
    parser.add_argument(
        "--out",
        required=True,
        type=pathlib.Path,
        help="Output directory for .pmtiles packs and parcels-index.json",
    )
    parser.add_argument(
        "--work-dir",
        type=pathlib.Path,
        default=None,
        help="Scratch directory for intermediate downloads/GeoJSONSeq (default: <out>/work)",
    )
    parser.add_argument(
        "--regions",
        nargs="+",
        default=["us-vt", "ca-nb"],
        choices=sorted(BUILDERS.keys()),
        help="Jurisdictions to build",
    )
    parser.add_argument("--repo", default=DEFAULT_REPO, help="GitHub repo hosting releases")
    parser.add_argument("--release-tag", default=DEFAULT_TAG, help="GitHub Release tag")
    args = parser.parse_args()

    for tool in ("tippecanoe", "ogr2ogr"):
        if not shutil.which(tool):
            sys.exit(f"Missing required tool on PATH: {tool}")

    out_dir: pathlib.Path = args.out.resolve()
    work_dir: pathlib.Path = (args.work_dir or (out_dir / "work")).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    work_dir.mkdir(parents=True, exist_ok=True)

    packs: list[dict[str, Any]] = []
    for region in args.regions:
        log(f"=== Building {region} ===")
        packs.extend(BUILDERS[region](work_dir, out_dir, args.repo, args.release_tag))

    packs.sort(key=lambda p: p["id"])
    index = {
        "version": 1,
        "generated": dt.date.today().isoformat(),
        "release_tag": args.release_tag,
        "min_zoom": 12,
        "max_zoom": 14,
        "source_layer": "parcels",
        "packs": packs,
    }
    index_path = out_dir / "parcels-index.json"
    index_path.write_text(json.dumps(index, indent=2) + "\n", encoding="utf-8")
    total_mb = sum(p["size"] for p in packs) / 1e6
    total_parcels = sum(p["parcels"] for p in packs)
    log(
        f"Done! Wrote {index_path} with {len(packs)} packs, "
        f"{total_parcels:,} parcels, {total_mb:.2f} MB total."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
