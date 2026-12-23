#!/usr/bin/env python3
"""
Build per-region public land vector tile packs (PMTiles) for the Atlix land
overlay. United States from USGS PAD-US 4.1 (public domain); Canada
(`--country ca`) from CPCAD plus provincial Crown land open data.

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

Canada (`--country ca`, see CA_SOURCES below for every source and licence):
  every province/territory gets CPCAD protected areas (OGL-Canada); NS, NB, ON
  and BC add provincial Crown land, SK adds Wildlife Habitat Protection Act
  lands. Packs over CA_SPLIT_BYTES are split into west-east bands
  (`ca-ON1`, `ca-ON2`, ...) with a `cover` box in the manifest.

Usage:
  python tools/build_land_tiles.py                      # all US states
  python tools/build_land_tiles.py --country ca         # all provinces
  python tools/build_land_tiles.py --country ca --provinces NS ON
  python tools/build_land_tiles.py --merge-root ~/repos/atlix-land-data
        # writes the combined root index.json (files as us/..., ca/...)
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
        if not polys:
            return None
        try:
            return shapely.union_all(polys)
        except shapely.errors.GEOSException:
            return shapely.MultiPolygon([q for p in polys for q in getattr(p, "geoms", [p])])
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


# ─── Canada ─────────────────────────────────────────────────────────────
# Every source below was checked for an open licence that allows commercial
# use. Attribution text is reproduced in atlix-land-data/ca/NOTICE.
# Not used (no clearly open, commercial-use Crown land layer found):
# AB (ownership sold/government only), NL (licence not confirmed), PE (no
# licence stated on the public land layer), YT/NT/NU (no ownership layer)
# -> CPCAD protected areas only.
# Added: QC public land use plan zones (PATP, CC-BY 4.0) as the separate
# `public_land_zone` category because they are planning zones, not ownership;
# MB provincial forests and Crown wildlife refuges/WMAs (Manitoba Open Data
# Licence), which cover only part of Manitoba's Crown land.
CA_NAMES = {
    "AB": "Alberta", "BC": "British Columbia", "MB": "Manitoba",
    "NB": "New Brunswick", "NL": "Newfoundland and Labrador",
    "NS": "Nova Scotia", "NT": "Northwest Territories", "NU": "Nunavut",
    "ON": "Ontario", "PE": "Prince Edward Island", "QC": "Quebec",
    "SK": "Saskatchewan", "YT": "Yukon",
}
# CPCAD LOC domain codes (1..13) -> province
CPCAD_LOC = {1: "AB", 2: "BC", 3: "MB", 4: "NB", 5: "NL", 6: "NT", 7: "NS",
             8: "NU", 9: "ON", 10: "PE", 11: "QC", 12: "SK", 13: "YT"}
CA_SOURCES = {
    # key: (kind, url, fields/where, province, licence)
    "cpcad": ("arcgis",
              "https://maps-cartes.ec.gc.ca/arcgis/rest/services/CWS_SCF/CPCAD/MapServer/0",
              ("OBJECTID,NAME_E,NAME_F,TYPE_E,OWNER_TYPE,OWNER_E,GOV_TYPE,MGMT_E,"
               "LOC,BIOME,STATUS", "BIOME<>'M'", 200),
              None, "OGL-Canada"),
    "ns_crown": ("socrata",
                 "https://data.novascotia.ca/resource/3nka-59nz.geojson?$limit=200000",
                 None, "NS", "OGL-Nova Scotia"),
    "nb_crown": ("socrata",
                 "https://gnb.socrata.com/resource/su5g-fr6f.geojson?$limit=200000",
                 None, "NB", "OGL-New Brunswick"),
    "on_unpatented": ("arcgis",
                      "https://ws.lioservices.lrc.gov.on.ca/arcgis2/rest/services/"
                      "LIO_OPEN_DATA/LIO_Open08/MapServer/34",
                      ("OBJECTID,LOCATION_DESCR", "1=1", 500), "ON", "OGL-Ontario"),
    "bc_crown": ("bcwfs", "https://openmaps.gov.bc.ca/geo/pub/wfs", None, "BC", "OGL-BC"),
    "sk_whpa": ("arcgis",
                "https://services3.arcgis.com/zcv98lgAl8xQ04cW/arcgis/rest/services/"
                "Wildlife_Habitat_Protection_Act3/FeatureServer/0",
                ("OBJECTID,PUBLICNM,DA_TYPE,MGMT_JUR,LEGISL", "1=1", 1000), "SK",
                "GOS Standard Unrestricted Use Data Licence v2.0"),
    # Local files prepared by hand (see tools/README.md):
    #   ogr2ogr -f GeoJSON qc_patp.geojson Affectation_s.shp -t_srs EPSG:4326
    "qc_patp": ("local", "qc_patp.geojson", None, "QC", "CC-BY 4.0 (Donnees Quebec)"),
    "mb_provforest": ("local", "mb_provforest.geojson", None, "MB",
                      "Manitoba Open Data Licence"),
    "mb_refuges": ("local", "mb_refuges.geojson", None, "MB",
                   "Manitoba Open Data Licence"),
    "mb_wma": ("local", "mb_wma.geojson", None, "MB", "Manitoba Open Data Licence"),
}
CA_PROVINCE_SOURCES = {"NS": ["ns_crown"], "NB": ["nb_crown"], "ON": ["on_unpatented"],
                       "BC": ["bc_crown"], "SK": ["sk_whpa"], "QC": ["qc_patp"],
                       "MB": ["mb_provforest", "mb_refuges", "mb_wma"]}
CA_SPLIT_BYTES = 30 * 1000 * 1000  # well under GitHub's 50 MB limit; quicker on cellular
# BC parcel classes that are not land a hunter can stand on (roads, rights of
# way, strata, air space).
BC_SKIP_CLASS = {"Road", "Interest", "Building Strata", "Bare Land Strata",
                 "Air Space", "Common Property", "Right of Way"}
# CPCAD OWNER_TYPE: 4 Indigenous, 6 individual landowners, 7 for-profit.
CPCAD_SKIP_OWNER = {4, 6, 7}
CPCAD_RULES = [  # (substring of TYPE_E, lowercased) -> category; first match wins
    ("quebec's national park", "provincial_park"),
    ("national park", "federal_park"),
    ("national marine conservation", "federal_park"),
    ("national historic", "federal_park"),
    ("national wildlife area", "wildlife_mgmt"),
    ("migratory bird sanctuary", "wildlife_mgmt"),
    ("wildlife management area", "wildlife_mgmt"),
    ("wildlife refuge", "wildlife_mgmt"), ("game preserve", "wildlife_mgmt"),
    ("game sanctuary", "wildlife_mgmt"), ("fish and wildlife", "wildlife_mgmt"),
    ("wildlife habitat", "wildlife_mgmt"), ("water fowl", "wildlife_mgmt"),
    ("waterfowl", "wildlife_mgmt"), ("muskrat habitat", "wildlife_mgmt"),
    ("deer yard", "wildlife_mgmt"), ("heronry", "wildlife_mgmt"),
    ("colony of birds", "wildlife_mgmt"),
    ("provincial park", "provincial_park"), ("territorial park", "provincial_park"),
    ("provincial recreation area", "provincial_park"),
    ("recreation site", "provincial_park"), ("conservancy", "provincial_park"),
    ("a - park", "provincial_park"),
]
CA_RANK = {"crown_land": 0}  # crown land draws first, protected areas on top


def cpcad_props(p: dict) -> tuple[str, dict] | None:
    if p.get("STATUS") == 0 or p.get("OWNER_TYPE") in CPCAD_SKIP_OWNER:
        return None
    st = CPCAD_LOC.get(p.get("LOC"))
    if st is None:
        return None
    t = (p.get("TYPE_E") or "").strip()
    tl = t.lower()
    cat = next((c for k, c in CPCAD_RULES if k in tl), None)
    if cat is None:
        if tl == "park" and p.get("OWNER_TYPE") == 2:
            cat = "provincial_park"
        else:
            cat = "conservation"
    return st, {
        "manager": cat,
        "agency": (p.get("MGMT_E") or p.get("OWNER_E") or "")[:80],
        "designation": t[:60],
        "name": (p.get("NAME_E") or p.get("NAME_F") or "").strip()[:80],
        "access": "UK", "country": "CA", "rank": 1,
    }


def crown_props(src: str, p: dict) -> dict | None:
    if src == "qc_patp":
        zone = (p.get("NOM_ZONE") or "").strip()
        voc = (p.get("VOCATION") or "").strip()
        if voc == "Privé" or zone == "Privé":
            return None
        label = zone or "Public land zone"
        if p.get("NOM_SZONE"):
            label = f"{label} - {p['NOM_SZONE']}"
        return {"manager": "public_land_zone",
                "agency": "Quebec Ministere des Ressources naturelles et des Forets",
                "designation": f"Public land use plan zone (not ownership)"
                                + (f": {voc}" if voc else ""),
                "name": label[:80], "access": "UK", "country": "CA", "rank": 0}
    if src == "mb_provforest":
        return {"manager": "crown_land", "agency": "Manitoba Natural Resources",
                "designation": "Provincial forest (Crown land; partial coverage)",
                "name": (p.get("PROV_FOREST_NAME") or "Provincial forest")[:80],
                "access": "UK", "country": "CA", "rank": 0}
    if src == "mb_refuges":
        if (p.get("OWNERSHIP") or "").strip() != "Crown":
            return None
        return {"manager": "wildlife_mgmt", "agency": "Manitoba Natural Resources",
                "designation": (p.get("TYPE") or "Wildlife refuge")[:60],
                "name": (p.get("NAME") or "Wildlife refuge")[:80],
                "access": "UK", "country": "CA", "rank": 1}
    if src == "mb_wma":
        return {"manager": "wildlife_mgmt", "agency": "Manitoba Natural Resources",
                "designation": "Wildlife Management Area",
                "name": (p.get("NAME_E") or "Wildlife Management Area")[:80],
                "access": "UK", "country": "CA", "rank": 1}
    agency = {"ns_crown": "Nova Scotia Natural Resources",
              "nb_crown": "New Brunswick Natural Resources and Energy Development",
              "on_unpatented": "Ontario Ministry of Natural Resources",
              "bc_crown": "Province of British Columbia",
              "sk_whpa": "Saskatchewan Ministry of Environment"}[src]
    designation, name = "Crown land", "Crown land"
    if src == "bc_crown":
        if p.get("PARCEL_CLASS") in BC_SKIP_CLASS:
            return None
        designation = f"Crown land ({p.get('OWNER_TYPE') or 'provincial'})"
        name = (p.get("PARCEL_NAME") or "Crown land")[:80]
    elif src == "sk_whpa":
        designation = "Wildlife Habitat Protection Act land"
        name = (p.get("PUBLICNM") or "Wildlife habitat protection").title()[:80]
    return {"manager": "crown_land", "agency": agency, "designation": designation,
            "name": name, "access": "UK", "country": "CA", "rank": 0}


def _http_json(url: str, data: dict | None = None, timeout: int = 300):
    import time
    import urllib.parse
    import urllib.request
    body = urllib.parse.urlencode(data).encode() if data else None
    for attempt in range(6):
        try:
            req = urllib.request.Request(url, data=body, headers={
                "User-Agent": "atlix-land-pipeline",
                **({"Content-Type": "application/x-www-form-urlencoded"} if body else {})})
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return json.loads(r.read())
        except Exception as e:  # noqa: BLE001 - network retries
            print(f"    retry {attempt}: {e}")
            time.sleep(10 * (attempt + 1))
    sys.exit(f"Download failed: {url}")


def opts_name(key: str) -> str:
    return CA_SOURCES[key][1]


def ca_download(key: str, raw: Path) -> Path:
    """Fetch one source into raw/<key> (pages) or raw/<key>.geojson. Cached."""
    kind, url, opts, _, _ = CA_SOURCES[key]
    if kind == "local":
        out = raw / opts_name(key)
        if not out.exists():
            sys.exit(f"{key}: expected local file {out} (see tools/README.md)")
        return out
    if kind == "socrata":
        out = raw / f"{key}.geojson"
        if not out.exists():
            print(f"  downloading {key}")
            out.write_text(json.dumps(_http_json(url)))
        return out
    out = raw / key
    if (out / "DONE").exists():
        return out
    out.mkdir(parents=True, exist_ok=True)
    print(f"  downloading {key} (paged, resumable)")
    if kind == "arcgis":
        fields, where, batch = opts
        ids = sorted(_http_json(f"{url}/query", {"where": where, "returnIdsOnly": "true",
                                                 "f": "json"})["objectIds"] or [])
        for i in range(0, len(ids), batch):
            page = out / f"p{i // batch:05d}.geojson"
            if page.exists():
                continue
            d = _http_json(f"{url}/query", {
                "objectIds": ",".join(map(str, ids[i:i + batch])), "outFields": fields,
                "outSR": "4326", "f": "geojson", "maxAllowableOffset": "0.00005"})
            page.write_text(json.dumps(d))
    else:  # BC ParcelMap parcel fabric via the DataBC WFS
        import urllib.parse
        n, i = 10000, 0
        while True:
            page = out / f"p{i // n:04d}.geojson"
            if not page.exists():
                q = urllib.parse.urlencode({
                    "service": "WFS", "version": "2.0.0", "request": "GetFeature",
                    "typeName": "pub:WHSE_CADASTRE.PMBC_PARCEL_FABRIC_POLY_SVW",
                    "outputFormat": "json", "srsName": "EPSG:4326",
                    "CQL_FILTER": "OWNER_TYPE IN ('Crown Provincial','Untitled Provincial')"
                                  " AND PARCEL_STATUS='Active'",
                    "propertyName": "PARCEL_FABRIC_POLY_ID,PARCEL_NAME,PARCEL_CLASS,"
                                    "OWNER_TYPE,SHAPE",
                    "sortBy": "PARCEL_FABRIC_POLY_ID", "count": n, "startIndex": i})
                page.write_text(json.dumps(_http_json(f"{url}?{q}", timeout=600)))
            if len(json.loads(page.read_text())["features"]) < n:
                break
            i += n
    (out / "DONE").write_text("ok")
    return out


def ca_features(path: Path):
    files = [path] if path.is_file() else sorted(path.glob("p*.geojson"))
    for f in files:
        for feat in json.loads(f.read_text()).get("features", []):
            if feat.get("geometry"):
                yield feat


def _tippecanoe(src: Path, out: Path, name: str, attribution: str,
                clip: list[float] | None = None) -> None:
    cmd = ["tippecanoe", "-o", str(out), "--force", "-q",
           "-l", LAYER_NAME, "-Z", str(MIN_ZOOM), "-z", str(MAX_ZOOM),
           "-n", name, "-A", attribution,
           "--read-parallel", "--detect-shared-borders",
           "--simplification=4", "--drop-densest-as-needed",
           "--coalesce-densest-as-needed", "--order-by=rank"]
    if clip:
        cmd.append("--clip-bounding-box=" + ",".join(f"{v:.5f}" for v in clip))
    subprocess.run(cmd + [str(src)], check=True)


def build_canada(args) -> None:
    import shapely
    if shutil.which("tippecanoe") is None:
        sys.exit("tippecanoe not found (brew install tippecanoe)")
    provs = {p.upper() for p in (args.provinces or CA_NAMES)}
    bad = provs - CA_NAMES.keys()
    if bad:
        sys.exit(f"Unknown province codes: {sorted(bad)}")
    raw = (args.raw or RAW_DIR / "ca").expanduser()
    work = LAND_DIR / "processed" / "ca"
    out_dir = args.out if args.out != OUT_DIR else OUT_DIR / "ca"
    for d in (raw, work, out_dir):
        d.mkdir(parents=True, exist_ok=True)

    print("Normalising Canadian sources ...")
    handles: dict[str, object] = {}
    counts: dict[str, int] = {}
    extents: dict[str, list[tuple[float, float]]] = {}

    def emit(st: str, props: dict, geom: dict) -> None:
        g = polygons_only(shapely.geometry.shape(geom))
        if g is None or g.is_empty:
            return
        if not g.is_valid:
            try:
                g = polygons_only(shapely.make_valid(g))
            except shapely.errors.GEOSException:
                g = g.buffer(0)
            if g is None or g.is_empty:
                return
        fh = handles.get(st)
        if fh is None:
            fh = handles[st] = (work / f"ca-{st}.geojsonl").open("w")
        fh.write(json.dumps({"type": "Feature", "properties": props,
                             "geometry": json.loads(shapely.to_geojson(g))},
                            separators=(",", ":")) + "\n")
        counts[st] = counts.get(st, 0) + 1
        c = g.centroid
        extents.setdefault(st, []).append((c.x, c.y))

    try:
        for feat in ca_features(ca_download("cpcad", raw)):
            r = cpcad_props(feat.get("properties") or {})
            if r and r[0] in provs:
                emit(r[0], r[1], feat["geometry"])
        for st in sorted(provs):
            for key in CA_PROVINCE_SOURCES.get(st, []):
                for feat in ca_features(ca_download(key, raw)):
                    props = crown_props(key, feat.get("properties") or {})
                    if props:
                        emit(st, props, feat["geometry"])
    finally:
        for fh in handles.values():
            fh.close()

    manifest_path = out_dir / "index.json"
    regions = []
    if manifest_path.exists():
        old = json.loads(manifest_path.read_text())
        regions = [r for r in old.get("regions", []) if r["id"][3:5] not in provs]
    for old in out_dir.glob("ca-*.pmtiles"):
        if old.name[3:5] in provs:
            old.unlink()
    attribution = "Contains information licensed under the Open Government Licence – Canada"
    for st in sorted(provs):
        src = work / f"ca-{st}.geojsonl"
        if not src.exists():
            print(f"  {st}: no features, skipped")
            continue
        name = CA_NAMES[st]
        whole = out_dir / f"ca-{st}.pmtiles"
        _tippecanoe(src, whole, f"Public land - {name}", attribution)
        parts = [(whole, None)]
        if whole.stat().st_size > CA_SPLIT_BYTES:
            k = -(-whole.stat().st_size // CA_SPLIT_BYTES) + 1
            xs = sorted(x for x, _ in extents[st])
            cuts = [xs[len(xs) * j // k] for j in range(1, k)]
            edges = [-180.0, *cuts, 180.0]
            whole.unlink()
            parts = []
            for j in range(k):
                part = out_dir / f"ca-{st}{j + 1}.pmtiles"
                _tippecanoe(src, part, f"Public land - {name} {j + 1}/{k}", attribution,
                            clip=[edges[j], -90.0, edges[j + 1], 90.0])
                parts.append((part, [edges[j], -90.0, edges[j + 1], 90.0]))
        for path, cover in parts:
            size = path.stat().st_size
            entry = {"id": path.stem, "name": name, "country": "CA", "province": st,
                     "file": path.name, "bytes": size, "sha256": sha256(path),
                     "features": counts.get(st, 0), **pmtiles_header(path)}
            if cover:
                entry["cover"] = cover
            regions.append(entry)
            print(f"  {path.stem}: {counts.get(st, 0):>7} features -> {size / 1e6:6.1f} MB")
        if not args.keep_geojson:
            src.unlink()
    regions.sort(key=lambda r: r["id"])
    manifest_path.write_text(json.dumps({
        "version": 1,
        "generated": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "layer": LAYER_NAME,
        "attribution": "CPCAD (OGL-Canada); provincial Crown land under open government "
                       "licences, see NOTICE",
        "regions": regions,
    }, indent=1))
    total = sum(r["bytes"] for r in regions)
    print(f"Wrote {manifest_path} ({len(regions)} packs, {total / 1e6:.1f} MB total)")


def merge_root(repo: Path) -> None:
    """Combined manifest at the repo root; `file` paths include the folder."""
    regions, attributions = [], []
    for country in ("us", "ca"):
        m = repo / country / "index.json"
        if not m.exists():
            continue
        j = json.loads(m.read_text())
        attributions.append(j.get("attribution", ""))
        for r in j["regions"]:
            regions.append({**r, "file": f"{country}/{r['file']}"})
    (repo / "index.json").write_text(json.dumps({
        "version": 1,
        "generated": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "layer": LAYER_NAME, "attribution": "; ".join(a for a in attributions if a),
        "regions": regions,
    }, indent=1))
    print(f"Wrote {repo / 'index.json'} ({len(regions)} packs)")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--country", choices=["us", "ca"], default="us")
    ap.add_argument("--provinces", nargs="*", help="Canadian codes (default: all 13)")
    ap.add_argument("--raw", type=Path, help="download cache (default tools/land_data/raw/ca)")
    ap.add_argument("--merge-root", type=Path, metavar="REPO",
                    help="write REPO/index.json from REPO/us and REPO/ca manifests")
    ap.add_argument("--states", nargs="*", help="USPS codes (default: 50 states + DC)")
    ap.add_argument("--gdb", type=Path, help="official PADUS4_1Geodatabase.zip/.gdb")
    ap.add_argument("--parquet", type=Path, help="local PAD-US Fee GeoParquet")
    ap.add_argument("--out", type=Path, default=OUT_DIR)
    ap.add_argument("--keep-geojson", action="store_true")
    args = ap.parse_args()

    if args.merge_root:
        merge_root(args.merge_root.expanduser())
        return
    if args.country == "ca":
        build_canada(args)
        return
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
