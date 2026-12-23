#!/usr/bin/env python3
"""
Build offline PMTiles packs of hunting management unit boundaries for the Atlix
"Hunting Units" map overlay, plus `hunting-units-index.json`.

One pack per province (layer `hunting_units`, zoom 4-12). Every feature has:
  unit    unit number or code as hunters know it (e.g. "12A", "1-15", "539")
  name    unit name when the agency publishes one
  kind    "Wildlife Management Unit", "Wildlife Management Zone", ...
  agency  the publishing agency
  prov    two-letter province code

Only sources with an open licence that allows commercial use are included
(see SOURCES). US states are included only where the agency's published data
carries an explicit grant of unrestricted use (public domain / CC0 / "no
restrictions on use, reproduction or distribution"). Most state agency hubs only
carry a disclaimer, so those states are skipped; see tools/README.md.
Source keys: Canadian provinces are two letters ("ON"); US states are "US-MI".

Usage:
  python tools/build_hunting_units.py                 # all provinces
  python tools/build_hunting_units.py --provinces ON AB
  python tools/build_hunting_units.py --provinces US-MI US-NE US-KY US-VT \
      --base-index https://github.com/markCwatson/atlix-land-data/releases/download/hunting-units-v1/hunting-units-index.json
Output (git-ignored): tools/land_data/hunting_units/ca-ON.pmtiles ... and
hunting-units-index.json. Upload them to the GitHub release
`hunting-units-v1` of markCwatson/atlix-land-data (see tools/README.md).

Needs: GDAL (ogr2ogr), tippecanoe.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import shutil
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
RAW_DIR = TOOLS_DIR / "land_data" / "raw" / "hunting_units"
WORK_DIR = TOOLS_DIR / "land_data" / "processed" / "hunting_units"
OUT_DIR = TOOLS_DIR / "land_data" / "hunting_units"
LAYER = "hunting_units"  # must match kHuntingUnitSourceLayer in the app
MIN_ZOOM, MAX_ZOOM = 4, 12
UA = "AtlixOutdoors-HuntingUnitBuilder/1.0"
RELEASE_TAG = "hunting-units-v1"

# prov -> source. "unit"/"name" are source field names (or callables on props).
SOURCES = {
    "ON": dict(
        name="Ontario", kind="Wildlife Management Unit",
        agency="Ontario Ministry of Natural Resources and Forestry",
        arcgis="https://ws.lioservices.lrc.gov.on.ca/arcgis2/rest/services/LIO_OPEN_DATA/LIO_Open05/MapServer/5",
        unit="OFFICIAL_NAME", title="Ontario Wildlife Management Units (LIO)",
        license="Open Government Licence - Ontario",
        notice="Wildlife Management Unit, Ontario Ministry of Natural Resources and Forestry, via Land Information Ontario. Contains information licensed under the Open Government Licence - Ontario. https://www.ontario.ca/page/open-government-licence-ontario",
    ),
    "AB": dict(
        name="Alberta", kind="Wildlife Management Unit",
        agency="Alberta Environment and Protected Areas",
        arcgis="https://geospatial.alberta.ca/mimas/rest/services/boundaries/fishwild_wildlife_mgmt_unit_public/FeatureServer/0",
        unit=lambda p: str(int(p["WMUNIT_CODE"])), uname="WMUNIT_NAME",
        title="Alberta Wildlife Management Units",
        license="Open Government Licence - Alberta",
        notice="Wildlife Management Unit, Government of Alberta. Contains information licensed under the Open Government Licence - Alberta. https://open.alberta.ca/licence",
    ),
    "BC": dict(
        name="British Columbia", kind="Wildlife Management Unit",
        agency="BC Ministry of Water, Land and Resource Stewardship",
        arcgis="https://delivery.maps.gov.bc.ca/arcgis/rest/services/whse/bcgw_pub_whse_wildlife_management/MapServer/23",
        unit="WILDLIFE_MGMT_UNIT_ID", uname="GAME_MANAGEMENT_ZONE_NAME",
        title="BC Wildlife Management Units",
        license="Open Government Licence - British Columbia",
        notice="Wildlife Management Units, Province of British Columbia (DataBC). Contains information licensed under the Open Government Licence - British Columbia. https://www2.gov.bc.ca/gov/content/data/policy-standards/open-data/open-government-licence-bc",
    ),
    "SK": dict(
        name="Saskatchewan", kind="Wildlife Management Zone",
        agency="Saskatchewan Ministry of Environment",
        arcgis="https://gis.saskatchewan.ca/arcgis/rest/services/WildlifeManagement/MapServer/0",
        unit="ZONE_NUM", uname="DA_NAME", title="Saskatchewan Wildlife Management Zones",
        license="Government of Saskatchewan Standard Unrestricted Use Data Licence v2.0",
        notice="Wildlife Management Zones, Government of Saskatchewan. Used under the Government of Saskatchewan Standard Unrestricted Use Data Licence (Version 2.0).",
    ),
    "NB": dict(
        name="New Brunswick", kind="Wildlife Management Zone",
        agency="New Brunswick Natural Resources and Energy Development",
        arcgis="https://gis-erd-der.gnb.ca/server/rest/services/OpenData/WMZ/FeatureServer/0",
        unit=lambda p: str(p["WMZ"]), title="New Brunswick Wildlife Management Zones",
        license="Open Government Licence - New Brunswick",
        notice="Wildlife Management Zones, Province of New Brunswick (GeoNB). Contains information licensed under the Open Government Licence - New Brunswick. https://www2.gnb.ca/content/dam/gnb/Corporate/pdf/OpenDataLicence-e.pdf",
    ),
    "NS": dict(
        name="Nova Scotia", kind="Deer Management Zone",
        agency="Nova Scotia Department of Natural Resources and Renewables",
        geojson="https://data.novascotia.ca/resource/m6qa-i3w9.geojson?$limit=5000",
        unit=lambda p: str(int(float(p["deer_zone"]))), title="Nova Scotia Deer Management Zones",
        license="Open Government Licence - Nova Scotia",
        notice="Deer Management Zones, Province of Nova Scotia. Contains information licensed under the Open Government Licence - Nova Scotia. https://novascotia.ca/opendata/licence.asp",
    ),
    "MB": dict(
        name="Manitoba", kind="Game Hunting Area",
        agency="Manitoba Natural Resources and Northern Development",
        geojson="https://geoportal.gov.mb.ca/api/download/v1/items/432b94732cb14b66900fbbe303c19eb9/geojson?layers=1",
        unit="GHA", title="Manitoba Game Hunting Areas",
        license="OpenMB Information and Data Use License",
        notice="Game Hunting Areas, Province of Manitoba. Used under the OpenMB Information and Data Use Licence. https://www.gov.mb.ca/openmb/infomb/",
    ),

    # ---- United States (state wildlife agencies). Only states whose published
    # data carries an explicit grant of unrestricted use / public domain terms.
    "US-MI": dict(
        name="Michigan", kind="Deer Management Unit",
        agency="Michigan Department of Natural Resources",
        arcgis="https://services3.arcgis.com/Jdnp1TjADvSDxMAX/arcgis/rest/services/WILDGameSpeciesManagementUnitsAndZonesOPENDATA/FeatureServer/3",
        unit="DeerManagementUnit", uname="MangementUnitName",
        title="Michigan Deer Management Units",
        license="Michigan DNR open data: public record, no restrictions on use, reproduction or distribution",
        notice="Deer Management Units, Michigan Department of Natural Resources. Public record with no restrictions on use, reproduction or distribution; provided as is.",
    ),
    "US-NE": dict(
        name="Nebraska", kind="Deer Management Unit",
        agency="Nebraska Game and Parks Commission",
        arcgis="https://services5.arcgis.com/IOshH1zLrIieqrNk/arcgis/rest/services/Deer_Mangement_Units_2022/FeatureServer/0",
        unit="UnitName", title="Nebraska Deer Management Units",
        license="Nebraska Game and Parks Commission: no restrictions on use and distribution",
        notice="Deer Management Units, Nebraska Game and Parks Commission. No restrictions on use and distribution; for reference only.",
    ),
    "US-KY": dict(
        name="Kentucky", kind="Deer Management Zone",
        agency="Kentucky Department of Fish and Wildlife Resources",
        arcgis="https://services3.arcgis.com/ghsX9CKghMvyYjBU/arcgis/rest/services/Ky_KDFWR_Annual_Deer_Management_Zones_WM_gdb/FeatureServer/0",
        unit="CURRENTZONE", title="Kentucky Annual Deer Management Zones",
        license="CC0 1.0 (Kentucky Division of Geographic Information); credit KDFWR",
        notice="Deer Management Zones, Kentucky Department of Fish and Wildlife Resources (via Kentucky Division of Geographic Information). Released under CC0 1.0.",
    ),
    "US-VT": dict(
        name="Vermont", kind="Wildlife Management Unit",
        agency="Vermont Fish and Wildlife Department / Agency of Natural Resources",
        arcgis="https://anrmaps.vermont.gov/arcgis/rest/services/Open_Data/OPENDATA_ANR_BOUNDARIES_SP_NOCACHE_v2/MapServer/164",
        unit="BOUNDARY", title="Vermont Wildlife Management Units",
        license="Vermont ANR open data: free of known copyright restrictions",
        notice="Wildlife Management Units, Vermont Agency of Natural Resources (Vermont Open Geodata). Free of known copyright restrictions.",
    ),
}


def split_key(key: str) -> tuple[str, str]:
    """"ON" -> ("ca", "ON"); "US-MI" -> ("us", "MI")."""
    if key.startswith("US-"):
        return "us", key[3:]
    return "ca", key


def log(m: str) -> None:
    print(m, flush=True)


def http(url: str, timeout: int = 300) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    return urllib.request.urlopen(req, timeout=timeout).read()


def fetch_arcgis(url: str, out: Path) -> None:
    feats, off, page = [], 0, 100
    while True:
        q = urllib.parse.urlencode({
            "where": "1=1", "outFields": "*", "outSR": "4326", "f": "geojson",
            "resultOffset": off, "resultRecordCount": page,
            "maxAllowableOffset": "0.0005"})
        d = json.loads(http(f"{url}/query?{q}"))
        got = d.get("features", [])
        feats += got
        if not got or (len(got) < page and not d.get("exceededTransferLimit")):
            break
        off += len(got)
    out.write_text(json.dumps({"type": "FeatureCollection", "features": feats}))


def prop(spec, p: dict) -> str:
    if spec is None:
        return ""
    try:
        v = spec(p) if callable(spec) else p.get(spec)
    except (ValueError, KeyError, TypeError):
        return ""  # blank or malformed record, e.g. Alberta's unnumbered placeholder polygon
    return "" if v is None else str(v).strip()


def build_one(key: str, s: dict) -> dict | None:
    country, prov = split_key(key)
    RAW_DIR.mkdir(parents=True, exist_ok=True)
    WORK_DIR.mkdir(parents=True, exist_ok=True)
    raw = RAW_DIR / f"{country}_{prov.lower()}.geojson" if country == "us" else RAW_DIR / f"{prov.lower()}.geojson"
    if not raw.exists():
        log(f"{key}: downloading {s.get('arcgis') or s.get('geojson')}")
        if "arcgis" in s:
            fetch_arcgis(s["arcgis"], raw)
        else:
            raw.write_bytes(http(s["geojson"]))
    # Tag each feature with its unit key, then dissolve by unit so a unit that is
    # published as several polygon records is one feature.
    d = json.loads(raw.read_text())
    tagged = WORK_DIR / f"{country}_{prov.lower()}_tagged.geojson"
    names: dict[str, str] = {}
    feats = []
    for f in d["features"]:
        if not f.get("geometry"):
            continue
        p = f["properties"]
        u = prop(s["unit"], p)
        if not u:
            continue
        names.setdefault(u, prop(s.get("uname"), p))
        feats.append({"type": "Feature", "properties": {"unit": u}, "geometry": f["geometry"]})
    tagged.write_text(json.dumps({"type": "FeatureCollection", "features": feats}))
    dissolved = WORK_DIR / f"{country}_{prov.lower()}_units.geojsons"
    subprocess.run([
        "ogr2ogr", "-f", "GeoJSONSeq", "-simplify", "0.0004", "-makevalid", str(dissolved), str(tagged),
        "-dialect", "SQLite", "-sql",
        f"SELECT unit, ST_Union(ST_Buffer(geometry, 0)) AS geometry FROM {tagged.stem} GROUP BY unit"],
        check=True)
    final = WORK_DIR / f"{country}_{prov.lower()}_final.geojsons"
    n = 0
    with dissolved.open() as src, final.open("w") as dst:
        for line in src:
            if not line.strip():
                continue
            f = json.loads(line.lstrip("\x1e"))
            u = f["properties"]["unit"]
            f["properties"] = {"unit": u, "name": names.get(u, ""), "kind": s["kind"],
                               "agency": s["agency"], "prov": prov, "country": country}
            dst.write(json.dumps(f, ensure_ascii=False) + "\n")
            n += 1
    if n == 0:
        log(f"{key}: no features, skipped")
        return None
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    pid = f"{country}-{prov.lower()}"
    out = OUT_DIR / f"{pid}.pmtiles"
    subprocess.run([
        "tippecanoe", "-o", str(out), "--force", "-q", "-l", LAYER, "-Z", str(MIN_ZOOM),
        "-z", str(MAX_ZOOM), "--no-tile-size-limit", "--no-feature-limit",
        "-n", s["title"], "-A", s["notice"][:200], str(final)], check=True)
    info = json.loads(subprocess.run(
        ["ogrinfo", "-json", "-so", "-al", str(final)], capture_output=True, text=True).stdout or "{}")
    ext = info.get("layers", [{}])[0].get("geometryFields", [{}])[0].get("extent") or [0, 0, 0, 0]
    sha = hashlib.sha256(out.read_bytes()).hexdigest()
    log(f"{key}: {n} units, {out.stat().st_size / 1e6:.2f} MB")
    return {"id": pid, "region": pid, "name": f"{s['name']} {s['kind']}s", "file": f"{pid}.pmtiles",
            "size": out.stat().st_size, "sha256": sha, "bounds": [round(x, 5) for x in ext],
            "units": n, "source": s["title"], "license": s["license"],
            "notice": s["notice"]}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--provinces", nargs="*",
                    help='source keys, e.g. ON AB US-MI (default: all)')
    ap.add_argument("--base-index", help="existing hunting-units-index.json (path or URL). "
                    "Packs in it that are not rebuilt in this run are kept in the new index.")
    args = ap.parse_args()
    for tool in ("ogr2ogr", "tippecanoe"):
        if shutil.which(tool) is None:
            sys.exit(f"{tool} not found")
    codes = [c.upper() for c in (args.provinces or SOURCES)]
    packs = [r for c in codes if (r := build_one(c, SOURCES[c]))]
    if args.base_index:
        raw = (http(args.base_index) if args.base_index.startswith("http")
               else Path(args.base_index).read_bytes())
        built = {p["id"] for p in packs}
        kept = [p for p in json.loads(raw)["packs"] if p["id"] not in built]
        packs = kept + packs
    idx = OUT_DIR / "hunting-units-index.json"
    idx.write_text(json.dumps({
        "version": 1, "release_tag": RELEASE_TAG, "source_layer": LAYER,
        "min_zoom": MIN_ZOOM, "max_zoom": MAX_ZOOM,
        "generated": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "packs": packs}, indent=1, ensure_ascii=False))
    log(f"Wrote {idx} ({len(packs)} packs)")


if __name__ == "__main__":
    main()
