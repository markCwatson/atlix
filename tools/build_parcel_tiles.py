#!/usr/bin/env python3
"""
Build offline PMTiles v3 private-property parcel packs for Atlix Outdoors.

Downloads verified open-data parcel datasets, normalizes attributes to a
compact schema, splits large jurisdictions into ~10-70 MB bounding-box chunks,
compiles each chunk into a PMTiles v3 vector tile archive (z12-z14, layer
parcels) via tippecanoe, and writes parcels-index.json.

Supported jurisdictions:
  - ca-bc : British Columbia ParcelMap BC Parcel Fabric (OGL-BC).
            Boundaries, PID, owner_type, acreage, municipality/regional district.
  - ca-nb : New Brunswick Digital Property Maps (GeoNB / Service New Brunswick,
            OGL-NB). Boundaries, PID, acreage, county (no owner names).
  - us-me : Maine GeoLibrary Statewide Standardized Parcels (Organized Towns,
            Public Data). Boundaries, parcel ID, address, town/county, acreage.
  - us-mt : Montana MSDI Statewide Cadastral Parcels (Public Domain).
            Boundaries, owner name, parcel ID, acreage, address, county, type.
  - us-nd : North Dakota GIS Hub Statewide Parcels (Public Data).
            Boundaries, GISID, acreage, county, township, ownership type.
  - us-nj : New Jersey NJGIN Statewide Parcels Composite (Public Data).
            Boundaries, PAMS_PIN, block/lot, acreage.
  - us-vt : Vermont Statewide Standardized Parcel Data (VCGI, Public Domain).
            Boundaries, owner name, SPAN parcel ID, acreage, address, type.
  - us-wi : Wisconsin SCO Statewide Parcels V12 2026 (Public Domain).
            Boundaries, owner name, parcel ID, acreage, address, county, class.
  - us-ar : Arkansas GIS Office Statewide CAMP Parcels (Public Domain).
            Boundaries, owner name, parcel ID, acreage, address, county, type.
  - us-de : Delaware FirstMap State Parcels 2.0 (Public Domain).
            Boundaries, PIN, acreage, county.
  - us-id : Idaho Dept. of Water Resources Public Parcels (Public Domain).
            Boundaries, PIN, acreage, county.
  - us-ma : MassGIS Level 3 Property Tax Parcels (Public Domain).
            Boundaries, owner name (joined from L3_ASSESS), parcel ID, acreage,
            address, municipality, land-use class.
  - us-nh : New Hampshire GRANIT Statewide Parcel Mosaic (Public Domain).
            Boundaries, NH_GIS_ID / PID, acreage, address, town, land-use class.
  - us-wv : West Virginia WVGISTC Tax Parcels 2026 (Public Domain).
            Boundaries, owner name, parcel ID, acreage, physical address, county.
  - us-ct : Connecticut Statewide CAMA & Parcel Layer (CT GIS Office / OPM,
            Public Domain). Boundaries, owner name, parcel ID, acreage, address,
            town, state use description.
  - us-dc : District of Columbia Common Ownership Lots (Open Data DC / OCTO,
            CC0 / Public Domain). Boundaries, owner name, SSL, acreage, address,
            neighborhood, property type.
  - us-hi : Hawaii Statewide Tax Map Key (TMK) Parcels (Hawaii DBEDT / OPSD,
            Public Domain). Boundaries, TMK parcel ID, acreage, county/island.
  - us-in : Indiana Statewide Parcel Boundaries (Indiana Geographic Information
            Office / IGIO, Public Domain). Boundaries, parcel ID, acreage,
            address, county, property class.
  - us-ny : New York Statewide Tax Parcels Public (NYS GIS Program Office,
            Public Domain). Boundaries, owner name, PRINT_KEY/SBL, acreage,
            address, municipality/county, owner type.
  - us-ut : Utah Statewide Parcels (UGRC Open SGID, CC0 / Public Domain).
            Boundaries, parcel ID, acreage, address, county, ownership type.
  - us-ia : Iowa Statewide Parcels (Iowa Geodata, Public Domain).
            Boundaries, owner name (DEEDHOLDER), parcel ID, acreage, county, class.
  - us-ne : Nebraska Statewide Parcels (NebraskaMap / OCIO, Public Domain).
            Boundaries, parcel ID, acreage, address, city, ownership type.
  - us-tn : Tennessee Property Boundaries Public Use (TN STS GIS, Public Domain).
            Boundaries, owner name, parcel ID, deeded acreage, address, county.
  - us-va : Virginia Statewide Parcels (VGIN 2026Q4, Public Domain).
            Boundaries, parcel ID, acreage, locality/county.
  - us-wa : Washington Statewide Current Parcels 2026 (WA GeoServices / OCIO,
            Public Domain). Boundaries, parcel ID, acreage, address, county.
  - us-nc : North Carolina OneMap Statewide Parcels (Public Domain).
            Boundaries, owner name, parcel ID, acreage, address, county, use.
  - us-co : Colorado Public Parcels (OIT, open counties only - 44 of 64,
            Public). Boundaries, owner name, parcel ID, acreage, address,
            county, land use.
  - us-ms : Mississippi MDEQ Statewide Parcels August 2024 (Public Data).
            Boundaries, owner name, parcel ID, acreage, address, county,
            tax status.
  - us-md : Maryland iMAP Parcel Boundaries / MDProperty View (Public Data).
            Boundaries, account ID, acreage, address, jurisdiction, land use.
  - us-oh : Ohio Statewide Parcels Public View (OGRIP / Ohio Geographically
            Referenced Information Program, Public Data). Boundaries, parcel
            ID, acreage, address, county, land-use code.
  - us-mn : Minnesota Parcels Compiled from Opt-In Open Data Counties
            (Minnesota Geospatial Commons, 60 of 87 counties). Boundaries,
            owner name, parcel ID, acreage, address, county, use class.
  - us-fl : Florida Statewide Cadastral (Florida Department of Revenue /
            Florida GIO, Public Records). Boundaries, owner name, parcel ID,
            acreage, address, county, DOR use code.
  - us-tx : Texas StratMap Land Parcels (Texas Geographic Information
            Office, hosted statewide copy, Public Data). Boundaries, owner name, parcel ID, acreage,
            address, county, land use.

Usage:
  python3 tools/build_parcel_tiles.py --out /tmp/parcel-build --regions ca-bc us-mt
  python3 tools/build_parcel_tiles.py --out /tmp/parcel-build --regions ca-bc \
      --merge-index /tmp/live-parcels-index.json --release-tag parcels-v1

Requirements:
  - tippecanoe >= 2.17 (with native .pmtiles v3 output)
  - ogr2ogr (GDAL) for reading GeoPackage / FileGDB / Shapefile sources
  - Python 3.10+ (stdlib only - no extra pip packages required)
"""

from __future__ import annotations

import argparse
import concurrent.futures
import csv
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
import zipfile
from typing import Any, Callable

SQM_PER_ACRE = 4046.8564224
SQFT_PER_ACRE = 43560.0
DEFAULT_REPO = "markCwatson/atlix-land-data"
DEFAULT_TAG = "parcels-v1"

# Source URLs (all open / public domain / OGL)
VT_HUB_ITEM_ID = "09cf47e1cf82465e99164762a04f3ce6"
VT_HUB_DOWNLOAD_API = (
    f"https://hub.arcgis.com/api/download/v1/items/{VT_HUB_ITEM_ID}/geopackage"
    "?redirect=false&layers=0"
)
NB_PARCELS_QUERY_URL = (
    "https://geonb.snb.ca/arcgis/rest/services/GeoNB_SNB_Parcels/MapServer/0/query"
)
BC_FGDB_ZIP_URL = (
    "https://pub.data.gov.bc.ca/datasets/4cf233c2-f020-4f7a-9b87-1923252fbc24/"
    "pmbc_parcel_fabric_poly_svw.zip"
)
MT_FGDB_ZIP_URL = (
    "https://ftpgeoinfo.msl.mt.gov/data/Spatial/MSDI/Cadastral/Parcels/Statewide/"
    "MTParcels_GDB.zip"
)
ME_FGDB_ZIP_URL = (
    "https://www.arcgis.com/sharing/rest/content/items/"
    "54cdfff41b214264997d291b76d69886/data"
)
ND_HUB_ITEM_ID = "ac6da1176038457db16e8debe3f1abaf"
ND_HUB_DOWNLOAD_API = (
    f"https://hub.arcgis.com/api/download/v1/items/{ND_HUB_ITEM_ID}/geopackage"
    "?redirect=false&layers=0"
)
WI_FGDB_ZIP_URL = (
    "https://web.s3.wisc.edu/parcels/v12_parcels/"
    "V12.0.0_Wisconsin_Parcels_2026_10.3_Uncompressed.zip"
)
NJ_FGDB_ZIP_URL = "https://geoapps.nj.gov/njgin/parcel/parcelsStatewide.gdb.zip"
NH_FGDB_ZIP_URL = (
    "https://ftp.granit.unh.edu/GRANIT_Data/Vector_Data/"
    "Administrative_and_Political_Boundaries/ParcelMosaic/"
    "20260601_NHParcelMosaic_Distributed_Geodatabase.zip"
)
AR_FGDB_ZIP_URL = (
    "https://geostor-vectors.s3.amazonaws.com/Planning_Cadastre/FGDB/"
    "PARCEL_POLYGON_CAMP.gdb.zip"
)
MA_FGDB_ZIP_URL = (
    "https://s3.us-east-1.amazonaws.com/download.massgis.digital.mass.gov/"
    "gdbs/l3parcels/MassGIS_L3_Parcels_gdb.zip"
)
WV_FGDB_ZIP_URL = (
    "https://data.wvgis.wvu.edu/pub/Clearinghouse/planningLanduseCadastres/"
    "Parcels/WVGISTC_2026/WV_WVGISTC_Tax_2026.gdb.zip"
)
DE_PARCELS_QUERY_URL = (
    "https://enterprise.firstmap.delaware.gov/arcgis/rest/services/"
    "PlanningCadastre/DE_StateParcels/FeatureServer/0/query"
)
ID_PARCELS_QUERY_URL = (
    "https://gis.idwr.idaho.gov/hosting/rest/services/"
    "Reference/Parcels/FeatureServer/0/query"
)
CT_HUB_ITEM_ID = "82a733423a244c43a9d4bf552954cea9"
CT_HUB_DOWNLOAD_API = (
    f"https://hub.arcgis.com/api/download/v1/items/{CT_HUB_ITEM_ID}/geopackage"
    "?redirect=false&layers=0"
)
DC_PARCELS_QUERY_URL = (
    "https://maps2.dcgis.dc.gov/DCGIS/rest/services/"
    "DCGIS_DATA/Property_and_Land_WebMercator/FeatureServer/40/query"
)
HI_SHP_ZIP_URL = "https://files.hawaii.gov/dbedt/op/gis/data/tmk_state.shp.zip"
IN_PARCELS_QUERY_URL = (
    "https://gisdata.in.gov/server/rest/services/Hosted/"
    "Parcel_Boundaries_of_Indiana_Current/FeatureServer/0/query"
)
NY_PARCELS_QUERY_URL = (
    "https://nysgeohub.ny.gov/arcgis/rest/services/"
    "Parcels/NYS_Tax_Parcels_Public/FeatureServer/1/query"
)
VA_FGDB_ZIP_URL = (
    "https://www.arcgis.com/sharing/rest/content/items/"
    "29627d7c051a47dc8ce71b4484531ab3/data"
)
IA_PARCELS_QUERY_URL = (
    "https://services3.arcgis.com/kd9gaiUExYqUbnoq/ArcGIS/rest/services/"
    "Iowa_Parcels_2017/FeatureServer/0/query"
)
NE_PARCELS_QUERY_URL = (
    "https://giscat.ne.gov/enterprise/rest/services/"
    "StatewideParcelsExternal/FeatureServer/0/query"
)
WA_PARCELS_QUERY_URL = (
    "https://services.arcgis.com/jsIt88o09Q0r1j8h/arcgis/rest/services/"
    "Current_Parcels/FeatureServer/0/query"
)
TN_PARCELS_QUERY_URL = (
    "https://services1.arcgis.com/YuVBSS7Y1of2Qud1/arcgis/rest/services/"
    "Tennessee_Property_Boundaries_Public_Use/FeatureServer/0/query"
)

NC_FGDB_ZIP_URL = (
    "https://dit-cgia-gis-data.s3.amazonaws.com/NCOM-data/parcels/"
    "nc-parcels-gdb-most-recent.zip"
)
CO_FGDB_ZIP_URL = (
    "https://www.arcgis.com/sharing/rest/content/items/"
    "3245c94414124882b331e35c14bb23a4/data"
)
MS_PARCELS_QUERY_URLS = [
    (
        "https://gis.mississippi.edu/server/rest/services/Cadastral/"
        "MS_Parcels_August_2024/MapServer/1/query"
    ),
    (
        "https://gis.mississippi.edu/server/rest/services/Cadastral/"
        "MS_Parcels_August_2024/MapServer/2/query"
    ),
]
MD_PARCELS_QUERY_URL = (
    "https://mdgeodata.md.gov/imap/rest/services/"
    "PlanningCadastre/MD_ParcelBoundaries/MapServer/0/query"
)

OH_PARCELS_QUERY_URL = (
    "https://services2.arcgis.com/MlJ0G8iWUyC7jAmu/arcgis/rest/services/"
    "OhioStatewidePacels_full_view/FeatureServer/0/query"
)
FL_PARCELS_QUERY_URL = (
    "https://services9.arcgis.com/Gh9awoU677aKree0/arcgis/rest/services/"
    "Florida_Statewide_Cadastral/FeatureServer/0/query"
)
TX_PARCELS_ZIP_URL = (
    "https://data.geographic.texas.gov/1d33dafb-6e9c-40ac-887d-f4577909ed9b/"
    "resources/stratmap26-landparcels_48_lp.zip"
)
# data.geographic.texas.gov (CloudFront) returns 403 unless the request carries
# a Referer from its own site.
TX_DOWNLOAD_REFERER = "https://data.geographic.texas.gov/"

# Hosted ArcGIS Online copy of the TxGIO StratMap statewide land parcels
# (compiled by BIS Consultants from county appraisal districts, acquired by
# TxGIO July 2024). Used because the TxGIO DataHub bulk downloads on
# data.geographic.texas.gov currently return HTTP 403 from CloudFront.
TX_PARCELS_QUERY_URL = (
    "https://services2.arcgis.com/iDGPUUUgFO4fjN9P/arcgis/rest/services/"
    "Texas_Land_Parcels/FeatureServer/0/query"
)

FL_COUNTY_MAP = {
    11: "Alachua", 12: "Baker", 13: "Bay", 14: "Bradford", 15: "Brevard",
    16: "Broward", 17: "Calhoun", 18: "Charlotte", 19: "Citrus", 20: "Clay",
    21: "Collier", 22: "Columbia", 23: "Miami-Dade", 24: "DeSoto", 25: "Dixie",
    26: "Duval", 27: "Escambia", 28: "Flagler", 29: "Franklin", 30: "Gadsden",
    31: "Gilchrist", 32: "Glades", 33: "Gulf", 34: "Hamilton", 35: "Hardee",
    36: "Hendry", 37: "Hernando", 38: "Highlands", 39: "Hillsborough",
    40: "Holmes", 41: "Indian River", 42: "Jackson", 43: "Jefferson",
    44: "Lafayette", 45: "Lake", 46: "Lee", 47: "Leon", 48: "Levy",
    49: "Liberty", 50: "Madison", 51: "Manatee", 52: "Marion", 53: "Martin",
    54: "Monroe", 55: "Nassau", 56: "Okaloosa", 57: "Okeechobee", 58: "Orange",
    59: "Osceola", 60: "Palm Beach", 61: "Pasco", 62: "Pinellas", 63: "Polk",
    64: "Putnam", 65: "St. Johns", 66: "St. Lucie", 67: "Santa Rosa",
    68: "Sarasota", 69: "Seminole", 70: "Sumter", 71: "Suwannee", 72: "Taylor",
    73: "Union", 74: "Volusia", 75: "Wakulla", 76: "Walton", 77: "Washington",
}

MN_PARCELS_QUERY_URL = (
    "https://enterprise.gisdata.mn.gov/aghost/rest/services/"
    "us_mn_state_mngeo/plan_parcels_open/FeatureServer/0/query"
)

MD_JURS_MAP = {
    "ALLE": "Allegany County", "ANNE": "Anne Arundel County",
    "BACI": "Baltimore City", "BACO": "Baltimore County",
    "CALV": "Calvert County", "CARO": "Caroline County",
    "CARR": "Carroll County", "CECI": "Cecil County",
    "CHAR": "Charles County", "DORC": "Dorchester County",
    "FRED": "Frederick County", "GARR": "Garrett County",
    "HARF": "Harford County", "HOWA": "Howard County",
    "KENT": "Kent County", "MONT": "Montgomery County",
    "PRIN": "Prince George's County", "QUEE": "Queen Anne's County",
    "SOME": "Somerset County", "STMA": "St. Mary's County",
    "TALB": "Talbot County", "WASH": "Washington County",
    "WICO": "Wicomico County", "WORC": "Worcester County",
}

WA_COUNTY_FIPS_MAP = {
    "001": "Adams", "003": "Asotin", "005": "Benton", "007": "Chelan",
    "009": "Clallam", "011": "Clark", "013": "Columbia", "015": "Cowlitz",
    "017": "Douglas", "019": "Ferry", "021": "Franklin", "023": "Garfield",
    "025": "Grant", "027": "Grays Harbor", "029": "Island", "031": "Jefferson",
    "033": "King", "035": "Kitsap", "037": "Kittitas", "039": "Klickitat",
    "041": "Lewis", "043": "Lincoln", "045": "Mason", "047": "Okanogan",
    "049": "Pacific", "051": "Pend Oreille", "053": "Pierce", "055": "San Juan",
    "057": "Skagit", "059": "Skamania", "061": "Snohomish", "063": "Spokane",
    "065": "Stevens", "067": "Thurston", "069": "Wahkiakum", "071": "Walla Walla",
    "073": "Whatcom", "075": "Whitman", "077": "Yakima",
}
UT_PARCELS_BASE_URL = (
    "https://services1.arcgis.com/99lidPhWCzftIe9K/ArcGIS/rest/services"
)
UT_COUNTIES = [
    ("Beaver", "Beaver County"),
    ("BoxElder", "Box Elder County"),
    ("Cache", "Cache County"),
    ("Carbon", "Carbon County"),
    ("Daggett", "Daggett County"),
    ("Davis", "Davis County"),
    ("Duchesne", "Duchesne County"),
    ("Emery", "Emery County"),
    ("Garfield", "Garfield County"),
    ("Grand", "Grand County"),
    ("Iron", "Iron County"),
    ("Juab", "Juab County"),
    ("Kane", "Kane County"),
    ("Millard", "Millard County"),
    ("Morgan", "Morgan County"),
    ("Piute", "Piute County"),
    ("Rich", "Rich County"),
    ("SaltLake", "Salt Lake County"),
    ("SanJuan", "San Juan County"),
    ("Sanpete", "Sanpete County"),
    ("Sevier", "Sevier County"),
    ("Summit", "Summit County"),
    ("Tooele", "Tooele County"),
    ("Uintah", "Uintah County"),
    ("Utah", "Utah County"),
    ("Wasatch", "Wasatch County"),
    ("Washington", "Washington County"),
    ("Wayne", "Wayne County"),
    ("Weber", "Weber County"),
]

NY_OWNER_TYPE_MAP = {
    "1": "Federal",
    "2": "State",
    "3": "County",
    "4": "City",
    "5": "Town",
    "6": "Village",
    "7": "Mixed Government",
    "8": "Private",
    "9": "Public School District / BOCES",
    "10": "Road Right of Way",
}

AR_PARCEL_TYPE_MAP = {
    "RI": "Residential (Improved)",
    "RV": "Residential (Vacant)",
    "AI": "Agricultural (Improved)",
    "AV": "Agricultural (Vacant)",
    "CI": "Commercial (Improved)",
    "CV": "Commercial (Vacant)",
    "II": "Industrial (Improved)",
    "IV": "Industrial (Vacant)",
    "EX": "Exempt / Public",
    "PS": "Public Service / Utility",
    "TM": "Timber",
    "MR": "Mineral",
}

NH_SLUC_MAP = {
    "11": "Residential (Single Family)",
    "12": "Residential (Multi-Family)",
    "13": "Residential (Vacant / Land)",
    "14": "Residential (Condo / Manufactured)",
    "21": "Commercial",
    "22": "Agricultural / Farm / Forest",
    "23": "Industrial",
    "24": "Utilities / Transportation",
    "31": "Exempt / Municipal / State",
    "32": "Exempt / Federal / Institutional",
    "99": "Other / Unclassified",
}

MA_USE_CODE_PREFIX_MAP = {
    "0": "Mixed Use",
    "1": "Residential",
    "2": "Open Space",
    "3": "Commercial",
    "4": "Industrial",
    "5": "Personal Property",
    "6": "Forest Land",
    "7": "Agricultural / Horticultural",
    "8": "Recreational Land",
    "9": "Exempt / Public",
}

WV_COUNTY_MAP = {
    "01": "Barbour", "02": "Berkeley", "03": "Boone", "04": "Braxton",
    "05": "Brooke", "06": "Cabell", "07": "Calhoun", "08": "Clay",
    "09": "Doddridge", "10": "Fayette", "11": "Gilmer", "12": "Grant",
    "13": "Greenbrier", "14": "Hampshire", "15": "Hancock", "16": "Hardy",
    "17": "Harrison", "18": "Jackson", "19": "Jefferson", "20": "Kanawha",
    "21": "Lewis", "22": "Lincoln", "23": "Logan", "24": "Marion",
    "25": "Marshall", "26": "Mason", "27": "McDowell", "28": "Mercer",
    "29": "Mineral", "30": "Mingo", "31": "Monongalia", "32": "Monroe",
    "33": "Morgan", "34": "Nicholas", "35": "Ohio", "36": "Pendleton",
    "37": "Pleasants", "38": "Pocahontas", "39": "Preston", "40": "Putnam",
    "41": "Raleigh", "42": "Randolph", "43": "Ritchie", "44": "Roane",
    "45": "Summers", "46": "Taylor", "47": "Tucker", "48": "Tyler",
    "49": "Upshur", "50": "Wayne", "51": "Webster", "52": "Wetzel",
    "53": "Wirt", "54": "Wood", "55": "Wyoming",
}

WI_PROPCLASS_MAP = {
    "1": "Residential",
    "2": "Commercial",
    "3": "Manufacturing",
    "4": "Agricultural",
    "5": "Undeveloped",
    "5M": "Agricultural Forest",
    "6": "Productive Forest",
    "7": "Other",
}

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


def download_file(url: str, dest: pathlib.Path, timeout: int = 600) -> pathlib.Path:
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


def ensure_unzipped_gdb(
    zip_url: str,
    zip_path: pathlib.Path,
    extract_dir: pathlib.Path,
) -> pathlib.Path:
    if extract_dir.suffix == ".gdb" and (extract_dir / "a00000001.gdbtable").exists():
        log(f"Using cached FGDB: {extract_dir}")
        return extract_dir
    existing = sorted(extract_dir.rglob("*.gdb")) if extract_dir.exists() else []
    if existing:
        log(f"Using cached FGDB: {existing[0]}")
        return existing[0]
    download_file(zip_url, zip_path)
    extract_dir.mkdir(parents=True, exist_ok=True)
    log(f"Extracting {zip_path.name} -> {extract_dir}")
    with zipfile.ZipFile(zip_path) as zf:
        zf.extractall(extract_dir)
    if extract_dir.suffix == ".gdb" and (extract_dir / "a00000001.gdbtable").exists():
        return extract_dir
    gdbs = sorted(extract_dir.rglob("*.gdb"))
    if not gdbs:
        raise RuntimeError(f"No .gdb directory found inside {zip_path}")
    return gdbs[0]


def ensure_unzipped_shp(
    zip_url: str, zip_path: pathlib.Path, extract_dir: pathlib.Path
) -> pathlib.Path:
    """Download and unzip a Shapefile archive, returning the first .shp path."""
    existing = list(extract_dir.rglob("*.shp")) if extract_dir.exists() else []
    if existing:
        return existing[0]
    download_file(zip_url, zip_path)
    log(f"Extracting {zip_path.name} ...")
    extract_dir.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(zip_path) as zf:
        zf.extractall(extract_dir)
    shps = list(extract_dir.rglob("*.shp"))
    if shps:
        return shps[0]
    raise RuntimeError(f"No .shp file found inside {zip_path}")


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


def pos_float(val: Any) -> float | None:
    if val is None:
        return None
    try:
        f = float(val)
        return f if math.isfinite(f) and f > 0 else None
    except (TypeError, ValueError):
        return None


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


def dedupe_identical_geometries(geojsonseq_path: pathlib.Path) -> tuple[int, int]:
    """Drop features whose geometry exactly repeats an earlier feature's geometry.

    Some sources stack many records on one footprint (e.g. Texas gulf-central had
    101,970 identical copies of a single polygon, and Florida condo towers stack
    units the same way). tippecanoe slows to a crawl on such stacks, while the
    rendered boundaries are unchanged by keeping only the first copy. Matching is
    by blake2b hash of the compact geometry JSON. Returns (kept, removed) and
    rewrites the file in place.
    """
    seen: set[bytes] = set()
    kept = 0
    removed = 0
    tmp_path = geojsonseq_path.with_suffix(geojsonseq_path.suffix + ".dedup")
    with geojsonseq_path.open("rb") as src, tmp_path.open("wb") as dst:
        for line in src:
            line = line.strip().lstrip(b"\x1e")
            if not line:
                continue
            geom = json.loads(line).get("geometry")
            key = hashlib.blake2b(
                json.dumps(geom, separators=(",", ":"), sort_keys=True).encode("utf-8"),
                digest_size=16,
            ).digest()
            if key in seen:
                removed += 1
                continue
            seen.add(key)
            kept += 1
            dst.write(line + b"\n")
    tmp_path.replace(geojsonseq_path)
    return kept, removed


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


def stream_ogr_to_pmtiles(
    *,
    region: str,
    src_path: pathlib.Path,
    layer: str | None,
    select_fields: list[str],
    chunk_names: dict[str, str],
    chunk_fn: Callable[[float, float], str],
    normalize_fn: Callable[[dict[str, Any]], dict[str, Any]],
    has_owner: bool,
    source_name: str,
    license_name: str,
    attribution: str,
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
    cleanup_seq: bool = True,
) -> list[dict[str, Any]]:
    """Stream an OGR dataset directly to chunked GeoJSONSeq, then compile to PMTiles v3."""
    chunks: dict[str, dict[str, Any]] = {
        cid: {
            "name": cname,
            "path": work_dir / f"{cid}.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        }
        for cid, cname in chunk_names.items()
    }

    cmd = [
        "ogr2ogr",
        "-f", "GeoJSONSeq",
        "-t_srs", "EPSG:4326",
        "-dim", "XY",
        "-skipfailures",
        "-lco", "COORDINATE_PRECISION=6",
    ]
    if select_fields:
        cmd.extend(["-select", ",".join(select_fields)])
    cmd.extend(["/vsistdout/", str(src_path)])
    if layer:
        cmd.append(layer)

    log(f"Streaming {region} via ogr2ogr ({src_path.name})...")
    proc = subprocess.Popen(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        bufsize=1 << 20,
    )
    assert proc.stdout is not None and proc.stderr is not None

    writers = {cid: open(c["path"], "w", encoding="utf-8") for cid, c in chunks.items()}
    total_written = 0
    try:
        for line in proc.stdout:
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
            # Sanity-check WGS84 bounds to filter corrupt geometries
            if bb[0] < -180 or bb[2] > 180 or bb[1] < -90 or bb[3] > 90:
                continue
            raw_p = feat.get("properties") or {}
            props = normalize_fn(raw_p)
            props["region"] = region

            mid_lon = (bb[0] + bb[2]) / 2.0
            mid_lat = (bb[1] + bb[3]) / 2.0
            cid = chunk_fn(mid_lon, mid_lat)
            c = chunks[cid]
            c["count"] += 1
            b = c["bbox"]
            if bb[0] < b[0]:
                b[0] = bb[0]
            if bb[1] < b[1]:
                b[1] = bb[1]
            if bb[2] > b[2]:
                b[2] = bb[2]
            if bb[3] > b[3]:
                b[3] = bb[3]
            out_feat = {"type": "Feature", "geometry": geom, "properties": props}
            writers[cid].write(json.dumps(out_feat, separators=(",", ":")) + "\n")
            total_written += 1
            if total_written % 250000 == 0:
                log(f"  {region}: streamed {total_written:,} parcels...")
    finally:
        for w in writers.values():
            w.close()

    stderr_txt = proc.stderr.read()
    rc = proc.wait()
    if rc != 0:
        raise RuntimeError(f"ogr2ogr failed for {region} (rc={rc}):\n{stderr_txt[-2000:]}")
    log(f"Streamed {total_written:,} parcels for {region} into {len(chunks)} chunks")

    def _tile_one(cid: str) -> dict[str, Any] | None:
        c = chunks[cid]
        if c["count"] == 0:
            if cleanup_seq and c["path"].exists():
                c["path"].unlink()
            return None
        log(f"  {cid}: {c['count']:,} parcels, bounds={[round(x, 3) for x in c['bbox']]}")
        pm_path = out_dir / f"{cid}.pmtiles"
        run_tippecanoe(
            c["path"],
            pm_path,
            name=f"Atlix Parcels - {c['name']}",
            description=f"Private property parcel boundaries for {c['name']}",
            attribution=attribution,
        )
        if cleanup_seq and c["path"].exists():
            c["path"].unlink()
        return make_pack_entry(
            pack_id=cid,
            region=region,
            name=c["name"],
            pmtiles_path=pm_path,
            bounds=c["bbox"],
            parcel_count=c["count"],
            has_owner=has_owner,
            source=source_name,
            license_name=license_name,
            repo=repo,
            release_tag=release_tag,
        )

    entries: list[dict[str, Any]] = []
    # Run 2 tippecanoe jobs concurrently to utilize multi-core CPU without RAM spikes
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        for entry in ex.map(_tile_one, list(chunks.keys())):
            if entry is not None:
                entries.append(entry)
    return entries


def build_british_columbia(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build British Columbia ParcelMap BC Parcel Fabric (OGL-BC) in 6 chunks."""
    gdb_path = ensure_unzipped_gdb(
        BC_FGDB_ZIP_URL, work_dir / "ca-bc.zip", work_dir / "ca-bc-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PID_FORMATTED")) or clean_str(raw_p.get("PID"))
        if not pid and raw_p.get("PIN") is not None:
            pid = f"PIN {raw_p.get('PIN')}"
        if pid:
            props["pid"] = pid
        area_sqm = pos_float(raw_p.get("FEATURE_AREA_SQM"))
        if area_sqm is not None:
            props["acres"] = round(area_sqm / SQM_PER_ACRE, 2)
        otype = clean_str(raw_p.get("OWNER_TYPE"))
        pclass = clean_str(raw_p.get("PARCEL_CLASS"))
        if otype and pclass and pclass.lower() not in otype.lower():
            props["owner_type"] = f"{otype} ({pclass})"
        elif otype or pclass:
            props["owner_type"] = otype or pclass
        muni = clean_str(raw_p.get("MUNICIPALITY"))
        rd = clean_str(raw_p.get("REGIONAL_DISTRICT"))
        if muni and muni.lower() != "rural":
            props["county"] = f"{muni}, {rd}" if rd and rd.lower() not in muni.lower() else muni
        elif rd:
            props["county"] = rd
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 53.5:
            return "ca-bc-north"
        if lon < -123.30 and lat < 51.2:
            return "ca-bc-van-island"
        if -123.30 <= lon < -121.40 and lat < 50.2:
            return "ca-bc-lower-mainland"
        if -121.40 <= lon < -118.30 and lat < 51.5:
            return "ca-bc-south-central"
        if lon >= -118.30 and lat < 51.5:
            return "ca-bc-southeast"
        return "ca-bc-central"

    return stream_ogr_to_pmtiles(
        region="ca-bc",
        src_path=gdb_path,
        layer="PMBC_PARCEL_FABRIC_POLY_SVW",
        select_fields=[
            "PID_FORMATTED",
            "PID",
            "PIN",
            "OWNER_TYPE",
            "PARCEL_CLASS",
            "MUNICIPALITY",
            "REGIONAL_DISTRICT",
            "FEATURE_AREA_SQM",
        ],
        chunk_names={
            "ca-bc-van-island": "British Columbia (Vancouver Island & Coast)",
            "ca-bc-lower-mainland": "British Columbia (Lower Mainland)",
            "ca-bc-south-central": "British Columbia (Thompson-Okanagan)",
            "ca-bc-southeast": "British Columbia (Kootenays)",
            "ca-bc-central": "British Columbia (Central Interior)",
            "ca-bc-north": "British Columbia (Northern BC)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="ParcelMap BC / GeoBC",
        license_name="Open Government Licence - British Columbia",
        attribution="© Province of British Columbia (ParcelMap BC, OGL-BC)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_montana(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Montana MSDI Statewide Cadastral Parcels (Public Domain) in 4 chunks."""
    gdb_path = ensure_unzipped_gdb(
        MT_FGDB_ZIP_URL, work_dir / "us-mt.zip", work_dir / "us-mt-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PARCELID"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OwnerName"))
        if owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("TotalAcres")) or pos_float(raw_p.get("GISAcres"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        ptype = clean_str(raw_p.get("PropType"))
        if ptype:
            props["owner_type"] = ptype
        addr1 = clean_str(raw_p.get("AddressLine1"))
        csz = clean_str(raw_p.get("CityStateZip"))
        if addr1 and csz:
            props["address"] = f"{addr1}, {csz}"
        elif addr1:
            props["address"] = addr1
        county = clean_str(raw_p.get("CountyName"))
        if county:
            props["county"] = f"{county} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -111.5:
            return "us-mt-nw" if lat >= 46.8 else "us-mt-sw"
        if lon < -108.5:
            return "us-mt-central"
        return "us-mt-east"

    return stream_ogr_to_pmtiles(
        region="us-mt",
        src_path=gdb_path,
        layer="OwnerParcel",
        select_fields=[
            "PARCELID",
            "OwnerName",
            "TotalAcres",
            "GISAcres",
            "PropType",
            "AddressLine1",
            "CityStateZip",
            "CountyName",
        ],
        chunk_names={
            "us-mt-nw": "Montana (Northwest)",
            "us-mt-sw": "Montana (Southwest)",
            "us-mt-central": "Montana (Central)",
            "us-mt-east": "Montana (East)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Montana State Library (MSDI Cadastral)",
        license_name="Montana Open Data (Public Domain)",
        attribution="© Montana State Library / MSDI Cadastral",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_maine(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Maine GeoLibrary Organized Towns Parcels (Public Data) in 3 chunks."""
    gdb_path = ensure_unzipped_gdb(
        ME_FGDB_ZIP_URL, work_dir / "us-me.zip", work_dir / "us-me-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("STATE_ID")) or clean_str(raw_p.get("MAP_BK_LOT"))
        if pid:
            props["pid"] = pid
        area_sqm = pos_float(raw_p.get("Shape_Area"))
        if area_sqm is not None:
            props["acres"] = round(area_sqm / SQM_PER_ACRE, 2)
        ptype = clean_str(raw_p.get("TYPE"))
        if ptype:
            props["owner_type"] = ptype
        addr = clean_str(raw_p.get("PROP_LOC"))
        town = clean_str(raw_p.get("TOWN"))
        county = clean_str(raw_p.get("COUNTY"))
        if addr and town:
            props["address"] = f"{addr}, {town}, ME"
        elif addr:
            props["address"] = addr
        if town and county:
            props["county"] = f"{town}, {county} County"
        elif county:
            props["county"] = f"{county} County"
        elif town:
            props["county"] = town
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat < 44.15:
            return "us-me-south"
        if lat < 45.10:
            return "us-me-central"
        return "us-me-north"

    return stream_ogr_to_pmtiles(
        region="us-me",
        src_path=gdb_path,
        layer="Parcels",
        select_fields=[
            "STATE_ID",
            "MAP_BK_LOT",
            "PROP_LOC",
            "TOWN",
            "COUNTY",
            "TYPE",
            "Shape_Area",
        ],
        chunk_names={
            "us-me-south": "Maine (South)",
            "us-me-central": "Maine (Central)",
            "us-me-north": "Maine (North)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Maine GeoLibrary (Organized Towns)",
        license_name="Maine Open Data (Public Domain)",
        attribution="© Maine GeoLibrary",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_north_dakota(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build North Dakota GIS Hub Statewide Parcels (Public Data) in 3 chunks."""
    gpkg_path = work_dir / "us-nd.gpkg"
    if not gpkg_path.exists():
        log("Resolving North Dakota GIS Hub GeoPackage download URL...")
        meta = http_get_json(ND_HUB_DOWNLOAD_API)
        result_url = meta.get("resultUrl")
        if not result_url:
            raise RuntimeError(f"Unexpected ND Hub response: {meta}")
        download_file(result_url, gpkg_path)

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("GISID")) or clean_str(raw_p.get("UniqueGISID"))
        if pid:
            props["pid"] = pid
        acres = pos_float(raw_p.get("CalculatedAcres"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        own = clean_str(raw_p.get("Ownership"))
        ftype = clean_str(raw_p.get("FeatureType"))
        if own and ftype and ftype.lower() not in own.lower():
            props["owner_type"] = f"{own} ({ftype})"
        elif own or ftype:
            props["owner_type"] = own or ftype
        county = clean_str(raw_p.get("CountyName"))
        twp = clean_str(raw_p.get("TownshipName"))
        if twp and county:
            props["county"] = f"{twp}, {county} County"
        elif county:
            props["county"] = f"{county} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -101.2:
            return "us-nd-west"
        if lon < -98.5:
            return "us-nd-central"
        return "us-nd-east"

    return stream_ogr_to_pmtiles(
        region="us-nd",
        src_path=gpkg_path,
        layer="Parcels",
        select_fields=[
            "GISID",
            "UniqueGISID",
            "CountyName",
            "TownshipName",
            "CalculatedAcres",
            "Ownership",
            "FeatureType",
        ],
        chunk_names={
            "us-nd-west": "North Dakota (West)",
            "us-nd-central": "North Dakota (Central)",
            "us-nd-east": "North Dakota (East)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="North Dakota GIS Hub",
        license_name="North Dakota Open Data (Public Domain)",
        attribution="© North Dakota GIS Hub",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_wisconsin(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Wisconsin SCO Statewide Parcels V12 2026 (Public Domain) in 8 chunks."""
    gdb_path = ensure_unzipped_gdb(
        WI_FGDB_ZIP_URL, work_dir / "us-wi.zip", work_dir / "us-wi-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PARCELID")) or clean_str(raw_p.get("STATEID"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OWNERNME1"))
        if owner:
            props["owner"] = owner
        acres = (
            pos_float(raw_p.get("GISACRES"))
            or pos_float(raw_p.get("ASSDACRES"))
            or pos_float(raw_p.get("DEEDACRES"))
        )
        if acres is not None:
            props["acres"] = round(acres, 2)
        pclass = clean_str(raw_p.get("PROPCLASS"))
        if pclass:
            # Map first class code if numeric/standard (e.g. "1" -> "Residential")
            code = pclass.split(",")[0].strip().upper()
            props["owner_type"] = WI_PROPCLASS_MAP.get(code, pclass)
        addr = clean_str(raw_p.get("SITEADRESS"))
        place = clean_str(raw_p.get("PLACENAME"))
        if addr and place and place.lower() not in addr.lower():
            props["address"] = f"{addr}, {place}, WI"
        elif addr:
            props["address"] = addr
        county = clean_str(raw_p.get("CONAME"))
        if county:
            props["county"] = f"{county.title()} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 45.0:
            return "us-wi-nw" if lon < -90.0 else "us-wi-ne"
        if lat >= 43.7:
            return "us-wi-wc" if lon < -90.0 else "us-wi-ec"
        if lon < -89.6:
            return "us-wi-sw"
        if lon < -88.4:
            return "us-wi-sc"
        return "us-wi-se-north" if lat >= 43.05 else "us-wi-se-south"

    return stream_ogr_to_pmtiles(
        region="us-wi",
        src_path=gdb_path,
        layer="V1200_WisconsinParcels_2026",
        select_fields=[
            "PARCELID",
            "STATEID",
            "OWNERNME1",
            "SITEADRESS",
            "PLACENAME",
            "PROPCLASS",
            "GISACRES",
            "ASSDACRES",
            "DEEDACRES",
            "CONAME",
        ],
        chunk_names={
            "us-wi-nw": "Wisconsin (Northwest)",
            "us-wi-ne": "Wisconsin (Northeast)",
            "us-wi-wc": "Wisconsin (West Central)",
            "us-wi-ec": "Wisconsin (East Central)",
            "us-wi-sw": "Wisconsin (Southwest)",
            "us-wi-sc": "Wisconsin (South Central)",
            "us-wi-se-north": "Wisconsin (Southeast - North)",
            "us-wi-se-south": "Wisconsin (Southeast - South)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Wisconsin State Cartographer's Office (V12 2026)",
        license_name="Wisconsin Open Data (Public Domain)",
        attribution="© Wisconsin State Cartographer's Office / WI DOA",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_new_jersey(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build New Jersey NJGIN Statewide Parcels Composite (Public Data) in 6 chunks."""
    gdb_path = ensure_unzipped_gdb(
        NJ_FGDB_ZIP_URL, work_dir / "us-nj.zip", work_dir / "us-nj-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PAMS_PIN"))
        if pid:
            props["pid"] = pid
        area_sqft = pos_float(raw_p.get("SHAPE_Area"))
        if area_sqft is not None:
            props["acres"] = round(area_sqft / SQFT_PER_ACRE, 2)
        block = clean_str(raw_p.get("BLOCK"))
        lot = clean_str(raw_p.get("LOT"))
        if block and lot:
            props["address"] = f"Block {block}, Lot {lot}"
        mun = clean_str(raw_p.get("MUN"))
        if mun:
            props["county"] = f"Municipality {mun}"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 40.55:
            if lon < -74.55:
                return "us-nj-nw"
            return "us-nj-ne-north" if lat >= 40.82 else "us-nj-ne-south"
        if lat >= 40.00:
            return "us-nj-central-west" if lon < -74.45 else "us-nj-central-east"
        return "us-nj-south"

    return stream_ogr_to_pmtiles(
        region="us-nj",
        src_path=gdb_path,
        layer="Cad_parcel",
        select_fields=["PAMS_PIN", "MUN", "BLOCK", "LOT", "SHAPE_Area"],
        chunk_names={
            "us-nj-nw": "New Jersey (Northwest)",
            "us-nj-ne-north": "New Jersey (Northeast - North)",
            "us-nj-ne-south": "New Jersey (Northeast - South)",
            "us-nj-central-west": "New Jersey (Central West)",
            "us-nj-central-east": "New Jersey (Central East)",
            "us-nj-south": "New Jersey (South)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="NJ Office of GIS (NJGIN)",
        license_name="New Jersey Open Data (Public Domain)",
        attribution="© New Jersey Office of GIS (NJGIN)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_vermont(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Download VCGI statewide parcels GeoPackage and split into North/South chunks."""
    gpkg_path = work_dir / "us-vt-parcels.gpkg"
    if not gpkg_path.exists():
        log("Resolving Vermont VCGI GeoPackage download URL...")
        meta = http_get_json(VT_HUB_DOWNLOAD_API)
        result_url = meta.get("resultUrl")
        if not result_url:
            raise RuntimeError(f"Unexpected VCGI download response: {meta}")
        download_file(result_url, gpkg_path)

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("SPAN"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OWNER1"))
        if owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("ACRESGL"))
        if acres is not None:
            props["acres"] = round(acres, 2)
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
        return props

    return stream_ogr_to_pmtiles(
        region="us-vt",
        src_path=gpkg_path,
        layer=None,
        select_fields=["SPAN", "OWNER1", "ACRESGL", "PROPTYPE", "E911ADDR", "TNAME", "DESCPROP"],
        chunk_names={
            "us-vt-north": "Vermont (North)",
            "us-vt-south": "Vermont (South)",
        },
        chunk_fn=lambda _lon, lat: "us-vt-north" if lat >= 43.90 else "us-vt-south",
        normalize_fn=normalize,
        has_owner=True,
        source_name="Vermont Center for Geographic Information (VCGI)",
        license_name="Vermont Open Data (Public Domain)",
        attribution="© Vermont Center for Geographic Information (VCGI)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def _fetch_nb_page(offset: int, page_size: int) -> list[dict[str, Any]]:
    params = urllib.parse.urlencode(
        {
            "where": "1=1",
            "outFields": "PID,COUNTY,Titles_Status,Shape_Area",
            "outSR": "4326",
            "geometryPrecision": "6",
            "resultOffset": str(offset),
            "resultRecordCount": str(page_size),
            "orderByFields": f"{oid_field} ASC",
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
                            area = pos_float(raw_p.get("Shape_Area"))
                            if area is not None:
                                props["acres"] = round(area / SQM_PER_ACRE, 2)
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


def stream_arcgis_rest_to_pmtiles(
    *,
    region: str,
    query_url: str,
    out_fields: str,
    chunk_names: dict[str, str],
    chunk_fn: Callable[[float, float], str],
    normalize_fn: Callable[[dict[str, Any]], dict[str, Any]],
    has_owner: bool,
    source_name: str,
    license_name: str,
    attribution: str,
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
    page_size: int = 2000,
    workers: int = 12,
    cleanup_seq: bool = True,
    oid_field: str = "OBJECTID",
    valid_bbox: tuple[float, float, float, float] | None = None,
    extra_query_urls: list[str] | None = None,
    dedupe_geometries: bool = False,
) -> list[dict[str, Any]]:
    """Paginate an ArcGIS FeatureServer/MapServer into chunked GeoJSONSeq -> PMTiles v3.

    extra_query_urls lets one jurisdiction span several layers with the same
    schema (e.g. Mississippi West + East); their pages are appended after the
    primary layer's pages.
    """
    offsets: list[Any] = []
    total = 0
    for layer_url in [query_url, *(extra_query_urls or [])]:
        layer_total, layer_offsets = _plan_arcgis_pages(layer_url, oid_field, page_size)
        total += layer_total
        offsets.extend((layer_url, key) for key in layer_offsets)
    log(f"Downloading {total:,} {region} parcels ({len(offsets)} pages, {workers} workers)...")
    return _stream_arcgis_pages(
        region=region,
        offsets=offsets,
        out_fields=out_fields,
        chunk_names=chunk_names,
        chunk_fn=chunk_fn,
        normalize_fn=normalize_fn,
        has_owner=has_owner,
        source_name=source_name,
        license_name=license_name,
        attribution=attribution,
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        workers=workers,
        cleanup_seq=cleanup_seq,
        oid_field=oid_field,
        valid_bbox=valid_bbox,
        page_size=page_size,
        dedupe_geometries=dedupe_geometries,
    )


def _plan_arcgis_pages(
    query_url: str, oid_field: str, page_size: int
) -> tuple[int, list[Any]]:
    count_url = f"{query_url}?where=1%3D1&returnCountOnly=true&f=json"
    total = int(http_get_json(count_url)["count"])

    # Prefer O(1) indexed OBJECTID range paging when OIDs are dense/contiguous
    oid_ranges: list[tuple[int, int]] | None = None
    try:
        stats_param = urllib.parse.quote(json.dumps([
            {"statisticType": "min", "onStatisticField": oid_field, "outStatisticFieldName": "min_oid"},
            {"statisticType": "max", "onStatisticField": oid_field, "outStatisticFieldName": "max_oid"},
        ]))
        sdata = http_get_json(f"{query_url}?where=1%3D1&outStatistics={stats_param}&f=json", timeout=30, retries=2)
        attrs = (sdata.get("features") or [{}])[0].get("attributes") or {}
        min_oid, max_oid = attrs.get("min_oid"), attrs.get("max_oid")
        if (
            min_oid is not None
            and max_oid is not None
            and (int(max_oid) - int(min_oid) + 1) <= max(total * 2, total + 10000)
        ):
            oid_ranges = [
                (lo, min(lo + page_size - 1, int(max_oid)))
                for lo in range(int(min_oid), int(max_oid) + 1, page_size)
            ]
    except Exception:
        oid_ranges = None

    if oid_ranges is None:
        # Some MapServer layers (e.g. Mississippi MDEQ) reject statistics and
        # offset pagination; fall back to the OBJECTID list, which is small.
        try:
            idata = http_get_json(
                f"{query_url}?where=1%3D1&returnIdsOnly=true&f=json", timeout=120, retries=3
            )
            ids = sorted(int(i) for i in (idata.get("objectIds") or []))
            if ids and len(ids) == total:
                oid_ranges = [
                    (ids[i], ids[min(i + page_size, len(ids)) - 1])
                    for i in range(0, len(ids), page_size)
                ]
                log(f"  {query_url.rsplit('/rest/', 1)[-1]}: paging by OBJECTID list ({len(ids):,} ids)")
        except Exception:
            oid_ranges = None

    if oid_ranges is not None:
        return total, list(oid_ranges)
    return total, list(range(0, total, page_size))


def _stream_arcgis_pages(
    *,
    region: str,
    offsets: list[Any],
    out_fields: str,
    chunk_names: dict[str, str],
    chunk_fn: Callable[[float, float], str],
    normalize_fn: Callable[[dict[str, Any]], dict[str, Any]],
    has_owner: bool,
    source_name: str,
    license_name: str,
    attribution: str,
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
    page_size: int,
    workers: int,
    cleanup_seq: bool,
    oid_field: str,
    valid_bbox: tuple[float, float, float, float] | None,
    dedupe_geometries: bool = False,
) -> list[dict[str, Any]]:
    chunks: dict[str, dict[str, Any]] = {
        cid: {
            "name": cname,
            "path": work_dir / f"{cid}.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        }
        for cid, cname in chunk_names.items()
    }

    def _fetch_page(page: Any) -> list[dict[str, Any]]:
        query_url, page_key = page
        if isinstance(page_key, tuple):
            lo, hi = page_key
            params = urllib.parse.urlencode({
                "where": f"{oid_field} >= {lo} AND {oid_field} <= {hi}",
                "outFields": out_fields,
                "outSR": "4326",
                "geometryPrecision": "6",
                "f": "geojson",
            })
        else:
            params = urllib.parse.urlencode({
                "where": "1=1",
                "outFields": out_fields,
                "outSR": "4326",
                "resultOffset": str(page_key),
                "resultRecordCount": str(page_size),
                "orderByFields": f"{oid_field} ASC",
                "geometryPrecision": "6",
                "f": "geojson",
            })
        data = http_get_json(f"{query_url}?{params}", timeout=120, retries=6)
        return data.get("features", [])

    writers = {cid: open(c["path"], "w", encoding="utf-8") for cid, c in chunks.items()}
    try:
        done_pages = 0
        with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
            batch_size = workers * 4
            for start in range(0, len(offsets), batch_size):
                batch = offsets[start : start + batch_size]
                futs = [ex.submit(_fetch_page, off) for off in batch]
                for fut in futs:
                    for feat in fut.result():
                        geom = feat.get("geometry")
                        if not geom or geom.get("type") not in ("Polygon", "MultiPolygon"):
                            continue
                        bb = geom_bbox(geom)
                        if bb is None:
                            continue
                        if bb[0] < -180 or bb[2] > 180 or bb[1] < -90 or bb[3] > 90:
                            continue
                        if valid_bbox is not None and (
                            bb[0] < valid_bbox[0] or bb[2] > valid_bbox[2] or bb[1] < valid_bbox[1] or bb[3] > valid_bbox[3]
                        ):
                            continue
                        raw_p = feat.get("properties") or {}
                        props = normalize_fn(raw_p)
                        if props is None:
                            continue
                        props["region"] = region
                        mid_lon = (bb[0] + bb[2]) / 2.0
                        mid_lat = (bb[1] + bb[3]) / 2.0
                        cid = chunk_fn(mid_lon, mid_lat)
                        c = chunks[cid]
                        c["count"] += 1
                        b = c["bbox"]
                        if bb[0] < b[0]:
                            b[0] = bb[0]
                        if bb[1] < b[1]:
                            b[1] = bb[1]
                        if bb[2] > b[2]:
                            b[2] = bb[2]
                        if bb[3] > b[3]:
                            b[3] = bb[3]
                        out_feat = {"type": "Feature", "geometry": geom, "properties": props}
                        writers[cid].write(json.dumps(out_feat, separators=(",", ":")) + "\n")
                    done_pages += 1
                if done_pages % 48 == 0 or done_pages == len(offsets):
                    got = sum(c["count"] for c in chunks.values())
                    log(f"  {region} progress: {done_pages}/{len(offsets)} pages ({got:,} parcels)")
    finally:
        for w in writers.values():
            w.close()

    def _tile_one(cid: str) -> dict[str, Any] | None:
        c = chunks[cid]
        if c["count"] == 0:
            if cleanup_seq and c["path"].exists():
                c["path"].unlink()
            return None
        if dedupe_geometries:
            kept, removed = dedupe_identical_geometries(c["path"])
            if removed:
                log(f"  {cid}: dropped {removed:,} features with duplicate geometry")
            c["count"] = kept
        log(f"  {cid}: {c['count']:,} parcels, bounds={[round(x, 3) for x in c['bbox']]}")
        pm_path = out_dir / f"{cid}.pmtiles"
        run_tippecanoe(
            c["path"],
            pm_path,
            name=f"Atlix Parcels - {c['name']}",
            description=f"Private property parcel boundaries for {c['name']}",
            attribution=attribution,
        )
        if cleanup_seq and c["path"].exists():
            c["path"].unlink()
        return make_pack_entry(
            pack_id=cid,
            region=region,
            name=c["name"],
            pmtiles_path=pm_path,
            bounds=c["bbox"],
            parcel_count=c["count"],
            has_owner=has_owner,
            source=source_name,
            license_name=license_name,
            repo=repo,
            release_tag=release_tag,
        )

    entries: list[dict[str, Any]] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        for entry in ex.map(_tile_one, list(chunks.keys())):
            if entry is not None:
                entries.append(entry)
    return entries


def build_new_hampshire(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build New Hampshire GRANIT Statewide Parcel Mosaic (Public Domain) in 2 chunks."""
    gdb_path = ensure_unzipped_gdb(
        NH_FGDB_ZIP_URL, work_dir / "us-nh.zip", work_dir / "us-nh-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("NH_GIS_ID")) or clean_str(raw_p.get("PID"))
        if pid:
            props["pid"] = pid
        area_sqft = pos_float(raw_p.get("Shape_Area"))
        if area_sqft is not None:
            props["acres"] = round(area_sqft / SQFT_PER_ACRE, 2)
        sluc = clean_str(raw_p.get("SLUC")) or clean_str(raw_p.get("SLU"))
        if sluc:
            props["owner_type"] = NH_SLUC_MAP.get(sluc, f"Land Use {sluc}")
        addr = clean_str(raw_p.get("StreetAddress"))
        town = clean_str(raw_p.get("Town"))
        if addr and town:
            props["address"] = f"{addr}, {town}, NH"
        elif addr:
            props["address"] = addr
        if town:
            props["county"] = town
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        return "us-nh-north" if lat >= 43.55 else "us-nh-south"

    return stream_ogr_to_pmtiles(
        region="us-nh",
        src_path=gdb_path,
        layer="ParcelCama",
        select_fields=["NH_GIS_ID", "PID", "Town", "SLUC", "SLU", "StreetAddress", "Shape_Area"],
        chunk_names={
            "us-nh-north": "New Hampshire (North)",
            "us-nh-south": "New Hampshire (South)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="NH GRANIT (UNH) Statewide Parcel Mosaic",
        license_name="New Hampshire Open Data (Public Domain)",
        attribution="NH GRANIT / University of New Hampshire (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_delaware(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Delaware FirstMap State Parcels 2.0 (Public Domain) in 2 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PIN"))
        if pid:
            props["pid"] = pid
        acres = pos_float(raw_p.get("ACRES"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        county = clean_str(raw_p.get("COUNTY"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        return "us-de-north" if lat >= 39.25 else "us-de-south"

    return stream_arcgis_rest_to_pmtiles(
        region="us-de",
        query_url=DE_PARCELS_QUERY_URL,
        out_fields="PIN,ACRES,COUNTY",
        chunk_names={
            "us-de-north": "Delaware (North / New Castle)",
            "us-de-south": "Delaware (Central & South)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Delaware FirstMap (State Parcels 2.0)",
        license_name="Delaware Open Data (Public Domain)",
        attribution="Delaware FirstMap / State of Delaware (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_west_virginia(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build West Virginia WVGISTC Tax Parcels 2026 (Public Domain) in 4 chunks."""
    gdb_path = ensure_unzipped_gdb(
        WV_FGDB_ZIP_URL, work_dir / "us-wv.zip", work_dir / "us-wv.gdb"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("GISPID")) or clean_str(raw_p.get("CleanParcelID"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("FullOwnerName")) or clean_str(raw_p.get("OWNER1"))
        if owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("CALC_ACRE"))
        if acres is None:
            area_sqm = pos_float(raw_p.get("Shape_Area"))
            if area_sqm is not None:
                acres = area_sqm / SQM_PER_ACRE
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("FullPhysicalAddress"))
        if addr:
            props["address"] = addr
        ccode = clean_str(raw_p.get("COUNTY")).zfill(2)
        cname = WV_COUNTY_MAP.get(ccode)
        if cname:
            props["county"] = f"{cname} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        ns = "n" if lat >= 38.80 else "s"
        ew = "w" if lon < -80.65 else "e"
        return f"us-wv-{ns}{ew}"

    return stream_ogr_to_pmtiles(
        region="us-wv",
        src_path=gdb_path,
        layer="MasterSurfWV_2026",
        select_fields=[
            "GISPID",
            "CleanParcelID",
            "FullOwnerName",
            "OWNER1",
            "CALC_ACRE",
            "FullPhysicalAddress",
            "COUNTY",
            "Shape_Area",
        ],
        chunk_names={
            "us-wv-nw": "West Virginia (Northwest)",
            "us-wv-ne": "West Virginia (Northeast)",
            "us-wv-sw": "West Virginia (Southwest)",
            "us-wv-se": "West Virginia (Southeast)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="WV GIS Technical Center (Tax Parcels 2026)",
        license_name="West Virginia Open Data (Public Domain)",
        attribution="WV GIS Technical Center / WV Property Valuation (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_arkansas(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Arkansas GIS Office Statewide CAMP Parcels (Public Domain) in 4 chunks."""
    gdb_path = ensure_unzipped_gdb(
        AR_FGDB_ZIP_URL, work_dir / "us-ar.zip", work_dir / "us-ar-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("ParcelId")) or clean_str(raw_p.get("CountyId"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OwnerName"))
        if owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("TaxArea"))
        if acres is None:
            area_sqm = pos_float(raw_p.get("Shape_Area"))
            if area_sqm is not None:
                acres = area_sqm / SQM_PER_ACRE
        if acres is not None:
            props["acres"] = round(acres, 2)
        ptype = clean_str(raw_p.get("ParcelType")).upper()
        if ptype:
            props["owner_type"] = AR_PARCEL_TYPE_MAP.get(ptype, ptype)
        addr = clean_str(raw_p.get("AdrLabel"))
        city = clean_str(raw_p.get("AdrCity"))
        if addr and city and city.lower() != "rural":
            props["address"] = f"{addr}, {city}, AR"
        elif addr:
            props["address"] = addr
        county = clean_str(raw_p.get("County"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        ns = "n" if lat >= 35.15 else "s"
        ew = "w" if lon < -92.45 else "e"
        return f"us-ar-{ns}{ew}"

    return stream_ogr_to_pmtiles(
        region="us-ar",
        src_path=gdb_path,
        layer="planning_cadastre_PARCEL_POLYGON_CAMP",
        select_fields=[
            "ParcelId",
            "CountyId",
            "OwnerName",
            "TaxArea",
            "ParcelType",
            "AdrLabel",
            "AdrCity",
            "County",
            "Shape_Area",
        ],
        chunk_names={
            "us-ar-nw": "Arkansas (Northwest)",
            "us-ar-ne": "Arkansas (Northeast)",
            "us-ar-sw": "Arkansas (Southwest)",
            "us-ar-se": "Arkansas (Southeast)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Arkansas GIS Office (Statewide CAMP Parcels)",
        license_name="Arkansas Open Data (Public Domain)",
        attribution="Arkansas GIS Office (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_massachusetts(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build MassGIS Level 3 Property Tax Parcels (Public Domain) in 4 chunks."""
    gdb_path = ensure_unzipped_gdb(
        MA_FGDB_ZIP_URL, work_dir / "us-ma.zip", work_dir / "us-ma-raw"
    )

    # Stream L3_ASSESS into a compact lookup dict keyed by LOC_ID for owner names
    log("Loading MassGIS L3_ASSESS table for owner/address join...")
    assess: dict[str, tuple[str, str, str, float | None, str]] = {}
    csv_proc = subprocess.Popen(
        [
            "ogr2ogr",
            "-f", "CSV",
            "-select", "LOC_ID,OWNER1,SITE_ADDR,CITY,LOT_SIZE,USE_CODE",
            "/vsistdout/",
            str(gdb_path),
            "L3_ASSESS",
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        bufsize=1 << 20,
    )
    assert csv_proc.stdout is not None and csv_proc.stderr is not None
    reader = csv.DictReader(csv_proc.stdout)
    for row in reader:
        loc_id = clean_str(row.get("LOC_ID"))
        if not loc_id or loc_id in assess:
            continue
        owner = clean_str(row.get("OWNER1"))
        addr = clean_str(row.get("SITE_ADDR"))
        city = clean_str(row.get("CITY"))
        lot_size = pos_float(row.get("LOT_SIZE"))
        uc = clean_str(row.get("USE_CODE"))
        assess[loc_id] = (owner, addr, city, lot_size, uc)
    csv_err = csv_proc.stderr.read()
    csv_rc = csv_proc.wait()
    if csv_rc != 0:
        raise RuntimeError(f"Failed to read L3_ASSESS (rc={csv_rc}): {csv_err[-1000:]}")
    log(f"Loaded {len(assess):,} MassGIS assessor records")

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        loc_id = clean_str(raw_p.get("LOC_ID"))
        pid = clean_str(raw_p.get("MAP_PAR_ID")) or loc_id
        if pid:
            props["pid"] = pid
        rec = assess.get(loc_id) if loc_id else None
        acres: float | None = None
        if rec:
            owner, addr, city, lot_size, uc = rec
            if owner:
                props["owner"] = owner
            if lot_size is not None:
                acres = lot_size
            if addr and city:
                props["address"] = f"{addr}, {city}, MA"
            elif addr:
                props["address"] = addr
            if city:
                props["county"] = city
            if uc:
                props["owner_type"] = MA_USE_CODE_PREFIX_MAP.get(uc[0], f"Use {uc}")
        if acres is None:
            area_sqm = pos_float(raw_p.get("SHAPE_Area"))
            if area_sqm is not None:
                acres = area_sqm / SQM_PER_ACRE
        if acres is not None:
            props["acres"] = round(acres, 2)
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -72.10:
            return "us-ma-west"
        if lon < -71.35:
            return "us-ma-central"
        return "us-ma-ne" if lat >= 42.30 else "us-ma-se"

    return stream_ogr_to_pmtiles(
        region="us-ma",
        src_path=gdb_path,
        layer="L3_TAXPAR_POLY",
        select_fields=["MAP_PAR_ID", "LOC_ID", "POLY_TYPE", "SHAPE_Area"],
        chunk_names={
            "us-ma-west": "Massachusetts (Western)",
            "us-ma-central": "Massachusetts (Central)",
            "us-ma-ne": "Massachusetts (Northeast / Metro North)",
            "us-ma-se": "Massachusetts (Southeast & Cape)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="MassGIS (Level 3 Property Tax Parcels)",
        license_name="Massachusetts Open Data (Public Domain)",
        attribution="MassGIS / Bureau of Geographic Information (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_idaho(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Idaho Dept. of Water Resources Public Parcels (Public Domain) in 3 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PIN"))
        if pid:
            props["pid"] = pid
        area_sqm = pos_float(raw_p.get("Shape__Area"))
        if area_sqm is not None:
            props["acres"] = round(area_sqm / SQM_PER_ACRE, 2)
        county = clean_str(raw_p.get("COUNTY"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 45.30:
            return "us-id-north"
        return "us-id-sw" if lon < -114.40 else "us-id-se"

    return stream_arcgis_rest_to_pmtiles(
        region="us-id",
        query_url=ID_PARCELS_QUERY_URL,
        out_fields="PIN,COUNTY,Shape__Area",
        chunk_names={
            "us-id-north": "Idaho (Panhandle & North)",
            "us-id-sw": "Idaho (Southwest / Treasure Valley)",
            "us-id-se": "Idaho (Southeast & Magic Valley)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Idaho Dept. of Water Resources (Public Parcels)",
        license_name="Idaho Open Data (Public Domain)",
        attribution="Idaho Dept. of Water Resources / IDWR (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )



def build_hawaii(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Hawaii Statewide TMK Parcels (Public Domain) in 2 chunks."""
    shp_path = ensure_unzipped_shp(
        HI_SHP_ZIP_URL, work_dir / "us-hi.zip", work_dir / "us-hi-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("TMK_txt")) or clean_str(raw_p.get("TMK"))
        if pid:
            props["pid"] = pid
        acres = pos_float(raw_p.get("GISAcres"))
        if acres is None:
            area_sqm = pos_float(raw_p.get("Shape_Area"))
            if area_sqm is not None:
                acres = area_sqm / SQM_PER_ACRE
        if acres is not None:
            props["acres"] = round(acres, 2)
        county = clean_str(raw_p.get("county"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        return "us-hi-oahu-kauai" if lon < -157.50 else "us-hi-maui-hawaii"

    return stream_ogr_to_pmtiles(
        region="us-hi",
        src_path=shp_path,
        layer=shp_path.stem,
        select_fields=["TMK_txt", "TMK", "county", "GISAcres", "Shape_Area"],
        chunk_names={
            "us-hi-oahu-kauai": "Hawaii (Oahu & Kauai)",
            "us-hi-maui-hawaii": "Hawaii (Maui & Hawaii Island)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Hawaii State Office of Planning & Sustainable Development (DBEDT)",
        license_name="Hawaii Open Data (Public Domain)",
        attribution="Hawaii State Office of Planning & Sustainable Development (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_connecticut(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Connecticut Statewide CAMA & Parcel Layer (Public Domain) in 3 chunks."""
    gpkg_path = work_dir / "us-ct.gpkg"
    if not gpkg_path.exists():
        log("Resolving Connecticut GIS Office GeoPackage download URL...")
        meta = http_get_json(CT_HUB_DOWNLOAD_API)
        result_url = meta.get("resultUrl")
        if not result_url:
            raise RuntimeError(f"Unexpected CT Hub response: {meta}")
        download_file(result_url, gpkg_path)

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("Parcel_ID"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("Owner"))
        co_owner = clean_str(raw_p.get("Co_Owner"))
        if owner and co_owner and co_owner.lower() not in owner.lower():
            props["owner"] = f"{owner} / {co_owner}"
        elif owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("Land_Acres"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("Location_1")) or clean_str(raw_p.get("Location"))
        town = clean_str(raw_p.get("Town_Name")) or clean_str(raw_p.get("Property_City"))
        if addr and town:
            props["address"] = f"{addr}, {town}, CT"
        elif addr:
            props["address"] = addr
        if town:
            props["county"] = town
        use_desc = clean_str(raw_p.get("State_Use_Description"))
        if use_desc:
            props["owner_type"] = use_desc
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -72.90:
            return "us-ct-west"
        if lon < -72.35:
            return "us-ct-central"
        return "us-ct-east"

    return stream_ogr_to_pmtiles(
        region="us-ct",
        src_path=gpkg_path,
        layer="Connecticut_CAMA_and_Parcel_Layer",
        select_fields=[
            "Parcel_ID",
            "Owner",
            "Co_Owner",
            "Location_1",
            "Location",
            "Town_Name",
            "Property_City",
            "Land_Acres",
            "State_Use_Description",
        ],
        chunk_names={
            "us-ct-west": "Connecticut (Western)",
            "us-ct-central": "Connecticut (Central)",
            "us-ct-east": "Connecticut (Eastern)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="CT GIS Office / OPM (Statewide CAMA & Parcel Layer)",
        license_name="Connecticut Open Data (Public Domain)",
        attribution="CT GIS Office / Office of Policy and Management (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_district_of_columbia(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build District of Columbia Common Ownership Lots (CC0 / Public Domain) in 1 chunk."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("SSL"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OWNERNAME"))
        if owner:
            props["owner"] = owner
        area_sqft = pos_float(raw_p.get("LANDAREA")) or pos_float(raw_p.get("CALCULATEDAREA"))
        if area_sqft is not None:
            props["acres"] = round(area_sqft / SQFT_PER_ACRE, 2)
        addr = clean_str(raw_p.get("PREMISEADD"))
        if addr:
            props["address"] = addr
        nbhd = clean_str(raw_p.get("NBHDNAME"))
        if nbhd:
            props["county"] = nbhd
        ptype = clean_str(raw_p.get("PROPTYPE"))
        if ptype:
            props["owner_type"] = ptype
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        return "us-dc-all"

    return stream_arcgis_rest_to_pmtiles(
        region="us-dc",
        query_url=DC_PARCELS_QUERY_URL,
        out_fields="SSL,OWNERNAME,PREMISEADD,NBHDNAME,PROPTYPE,LANDAREA,CALCULATEDAREA",
        chunk_names={"us-dc-all": "District of Columbia"},
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Open Data DC / OCTO (Common Ownership Lots)",
        license_name="Open Data DC (CC0 / Public Domain)",
        attribution="Open Data DC / Office of the Chief Technology Officer (CC0)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=12,
    )


def build_utah(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Utah UGRC Open SGID Statewide Parcels (29 counties, CC0) in 4 chunks."""
    chunk_names = {
        "us-ut-north": "Utah (Northern / Cache & Weber)",
        "us-ut-wasatch": "Utah (Wasatch Front / Salt Lake & Utah Valley)",
        "us-ut-east": "Utah (Eastern / Uintah & Colorado Plateau)",
        "us-ut-south": "Utah (Southern & Southwestern)",
    }

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 40.90:
            return "us-ut-north"
        if lon >= -111.30:
            return "us-ut-east"
        return "us-ut-wasatch" if lat >= 40.00 else "us-ut-south"

    chunks: dict[str, dict[str, Any]] = {
        cid: {
            "name": cname,
            "path": work_dir / f"{cid}.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        }
        for cid, cname in chunk_names.items()
    }

    writers = {cid: open(c["path"], "w", encoding="utf-8") for cid, c in chunks.items()}
    page_size = 2000
    workers = 12
    out_fields = "PARCEL_ID,PARCEL_ADD,PARCEL_CITY,OWN_TYPE,Shape__Area"
    try:
        for svc_suffix, county_label in UT_COUNTIES:
            qurl = f"{UT_PARCELS_BASE_URL}/Parcels_{svc_suffix}/FeatureServer/0/query"
            total = int(http_get_json(f"{qurl}?where=1%3D1&returnCountOnly=true&f=json")["count"])
            offsets = list(range(0, total, page_size))
            log(f"  us-ut ({county_label}): {total:,} parcels ({len(offsets)} pages)")

            def _fetch_ut_page(offset: int, _qurl: str = qurl) -> list[dict[str, Any]]:
                params = urllib.parse.urlencode({
                    "where": "1=1",
                    "outFields": out_fields,
                    "outSR": "4326",
                    "resultOffset": str(offset),
                    "resultRecordCount": str(page_size),
                    "orderByFields": f"{oid_field} ASC",
                    "geometryPrecision": "6",
                    "f": "geojson",
                })
                return http_get_json(f"{_qurl}?{params}", timeout=120, retries=6).get("features", [])

            with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
                batch_size = workers * 4
                for start in range(0, len(offsets), batch_size):
                    batch = offsets[start : start + batch_size]
                    futs = [ex.submit(_fetch_ut_page, off) for off in batch]
                    for fut in futs:
                        for feat in fut.result():
                            geom = feat.get("geometry")
                            if not geom or geom.get("type") not in ("Polygon", "MultiPolygon"):
                                continue
                            bb = geom_bbox(geom)
                            if bb is None or bb[0] < -180 or bb[2] > 180 or bb[1] < -90 or bb[3] > 90:
                                continue
                            raw_p = feat.get("properties") or {}
                            props: dict[str, Any] = {"region": "us-ut", "county": county_label}
                            pid = clean_str(raw_p.get("PARCEL_ID"))
                            if pid:
                                props["pid"] = pid
                            area_sqm = pos_float(raw_p.get("Shape__Area"))
                            if area_sqm is not None:
                                props["acres"] = round(area_sqm / SQM_PER_ACRE, 2)
                            addr = clean_str(raw_p.get("PARCEL_ADD"))
                            city = clean_str(raw_p.get("PARCEL_CITY"))
                            if addr and city:
                                props["address"] = f"{addr}, {city}, UT"
                            elif addr:
                                props["address"] = addr
                            own_type = clean_str(raw_p.get("OWN_TYPE"))
                            if own_type:
                                props["owner_type"] = own_type
                            mid_lon = (bb[0] + bb[2]) / 2.0
                            mid_lat = (bb[1] + bb[3]) / 2.0
                            cid = pick_chunk(mid_lon, mid_lat)
                            c = chunks[cid]
                            c["count"] += 1
                            b = c["bbox"]
                            if bb[0] < b[0]:
                                b[0] = bb[0]
                            if bb[1] < b[1]:
                                b[1] = bb[1]
                            if bb[2] > b[2]:
                                b[2] = bb[2]
                            if bb[3] > b[3]:
                                b[3] = bb[3]
                            writers[cid].write(
                                json.dumps(
                                    {"type": "Feature", "geometry": geom, "properties": props},
                                    separators=(",", ":"),
                                )
                                + "\n"
                            )
    finally:
        for w in writers.values():
            w.close()

    def _tile_one(cid: str) -> dict[str, Any] | None:
        c = chunks[cid]
        if c["count"] == 0:
            if c["path"].exists():
                c["path"].unlink()
            return None
        log(f"  {cid}: {c['count']:,} parcels, bounds={[round(x, 3) for x in c['bbox']]}")
        pm_path = out_dir / f"{cid}.pmtiles"
        run_tippecanoe(
            c["path"],
            pm_path,
            name=f"Atlix Parcels - {c['name']}",
            description=f"Private property parcel boundaries for {c['name']}",
            attribution="Utah Geospatial Resource Center / UGRC (CC0)",
        )
        if c["path"].exists():
            c["path"].unlink()
        return make_pack_entry(
            pack_id=cid,
            region="us-ut",
            name=c["name"],
            pmtiles_path=pm_path,
            bounds=c["bbox"],
            parcel_count=c["count"],
            has_owner=False,
            source="Utah Geospatial Resource Center (UGRC Open SGID)",
            license_name="Utah Open Data (CC0 / Public Domain)",
            repo=repo,
            release_tag=release_tag,
        )

    entries: list[dict[str, Any]] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        for entry in ex.map(_tile_one, list(chunks.keys())):
            if entry is not None:
                entries.append(entry)
    return entries


def build_indiana(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Indiana IGIO Statewide Parcel Boundaries (Public Domain) in 6 chunks."""
    # SHAPE__Area is in square degrees (WGS84); at ~40 deg N, 1 deg^2 ~= 9.485e9 m^2
    in_deg2_to_acres = (111320.0 * 111320.0 * math.cos(math.radians(40.0))) / SQM_PER_ACRE

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("state_parcel_id")) or clean_str(raw_p.get("parcel_id"))
        if pid:
            props["pid"] = pid
        area_deg2 = pos_float(raw_p.get("SHAPE__Area"))
        if area_deg2 is not None:
            props["acres"] = round(area_deg2 * in_deg2_to_acres, 2)
        addr = clean_str(raw_p.get("prop_add")) or clean_str(raw_p.get("dlgf_prop_address"))
        city = clean_str(raw_p.get("prop_city")) or clean_str(raw_p.get("dlgf_prop_address_city"))
        if addr and city:
            props["address"] = f"{addr}, {city}, IN"
        elif addr:
            props["address"] = addr
        county = clean_str(raw_p.get("tax_county"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        pclass = clean_str(raw_p.get("dlgf_prop_class_code"))
        if pclass:
            props["owner_type"] = f"Class {pclass}"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 40.75:
            return "us-in-nw" if lon < -86.35 else "us-in-ne"
        if lat >= 39.25:
            return "us-in-west-central" if lon < -86.15 else "us-in-east-central"
        return "us-in-sw" if lon < -86.35 else "us-in-se"

    return stream_arcgis_rest_to_pmtiles(
        region="us-in",
        query_url=IN_PARCELS_QUERY_URL,
        out_fields=(
            "state_parcel_id,parcel_id,prop_add,prop_city,"
            "dlgf_prop_address,dlgf_prop_address_city,"
            "tax_county,dlgf_prop_class_code,SHAPE__Area"
        ),
        chunk_names={
            "us-in-nw": "Indiana (Northwest / Lake & South Bend)",
            "us-in-ne": "Indiana (Northeast / Fort Wayne)",
            "us-in-west-central": "Indiana (West Central / Lafayette & West Indy)",
            "us-in-east-central": "Indiana (East Central / Indianapolis & Muncie)",
            "us-in-sw": "Indiana (Southwest / Evansville & Terre Haute)",
            "us-in-se": "Indiana (Southeast / Bloomington & Louisville Metro)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Indiana Geographic Information Office (IGIO Current Parcels)",
        license_name="Indiana Open Data (Public Domain)",
        attribution="Indiana Geographic Information Office / IGIO (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=14,
        oid_field="objectid",
    )


def build_new_york(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build New York Statewide Tax Parcels Public (Public Domain) in 8 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PRINT_KEY")) or clean_str(raw_p.get("SBL"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("PRIMARY_OWNER"))
        if owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("ACRES")) or pos_float(raw_p.get("CALC_ACRES"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("PARCEL_ADDR"))
        muni = clean_str(raw_p.get("MUNI_NAME"))
        if addr and muni:
            props["address"] = f"{addr}, {muni}, NY"
        elif addr:
            props["address"] = addr
        county = clean_str(raw_p.get("COUNTY_NAME"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        otype = clean_str(raw_p.get("OWNER_TYPE"))
        used_as = clean_str(raw_p.get("USED_AS_DESC"))
        if used_as:
            props["owner_type"] = used_as
        elif otype:
            props["owner_type"] = NY_OWNER_TYPE_MAP.get(otype, otype)
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -77.70:
            return "us-ny-west"
        if lon < -76.10:
            return "us-ny-finger-lakes"
        if lat >= 43.35:
            return "us-ny-north"
        if lon < -74.70:
            return "us-ny-central"
        if lat >= 42.15:
            return "us-ny-capital"
        if lat >= 41.00:
            return "us-ny-hudson"
        return "us-ny-nyc" if lon < -73.65 else "us-ny-long-island"

    return stream_arcgis_rest_to_pmtiles(
        region="us-ny",
        query_url=NY_PARCELS_QUERY_URL,
        out_fields=(
            "PRINT_KEY,SBL,PRIMARY_OWNER,OWNER_TYPE,PARCEL_ADDR,"
            "MUNI_NAME,COUNTY_NAME,ACRES,CALC_ACRES,USED_AS_DESC"
        ),
        chunk_names={
            "us-ny-west": "New York (Western / Buffalo & Southern Tier)",
            "us-ny-finger-lakes": "New York (Finger Lakes & Rochester)",
            "us-ny-central": "New York (Central / Syracuse & Binghamton)",
            "us-ny-north": "New York (North Country & Adirondacks)",
            "us-ny-capital": "New York (Capital Region & Mohawk Valley)",
            "us-ny-hudson": "New York (Hudson Valley & Catskills)",
            "us-ny-nyc": "New York (NYC Metro & Westchester South)",
            "us-ny-long-island": "New York (Long Island)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="NYS GIS Program Office (Statewide Tax Parcels Public)",
        license_name="New York State Open Data (Public Domain)",
        attribution="NYS GIS Program Office (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=14,
    )


def build_virginia(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Virginia VGIN Statewide Parcels (Public Domain) in 6 chunks."""
    gdb_path = ensure_unzipped_gdb(
        VA_FGDB_ZIP_URL, work_dir / "us-va.zip", work_dir / "us-va-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PARCELID")) or clean_str(raw_p.get("PTM_ID"))
        if pid:
            props["pid"] = pid
        area_sqm = pos_float(raw_p.get("SHAPE_Area"))
        if area_sqm is not None:
            props["acres"] = round(area_sqm / SQM_PER_ACRE, 2)
        loc = clean_str(raw_p.get("LOCALITY"))
        if loc:
            props["county"] = loc
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -80.20:
            return "us-va-sw"
        if lon < -78.30:
            return "us-va-valley"
        if lat >= 38.45:
            return "us-va-north"
        if lon >= -76.95:
            return "us-va-east"
        return "us-va-central" if lat >= 37.25 else "us-va-south"

    return stream_ogr_to_pmtiles(
        region="us-va",
        src_path=gdb_path,
        layer="VA_Parcels",
        select_fields=["PARCELID", "PTM_ID", "LOCALITY", "SHAPE_Area"],
        chunk_names={
            "us-va-sw": "Virginia (Southwest & Blue Ridge)",
            "us-va-valley": "Virginia (Shenandoah Valley & Western Piedmont)",
            "us-va-north": "Virginia (Northern / NoVA)",
            "us-va-central": "Virginia (Central / Richmond)",
            "us-va-south": "Virginia (Southside)",
            "us-va-east": "Virginia (Hampton Roads & Eastern Shore)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Virginia Geographic Information Network (VGIN 2026Q4)",
        license_name="Virginia Open Data (Public Domain)",
        attribution="Virginia Geographic Information Network / VGIN (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_iowa(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Iowa Statewide Parcels (Public Domain, with owner names) in 4 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("STATEPARID")) or clean_str(raw_p.get("PARCELNUMB"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("DEEDHOLDER"))
        if owner:
            props["owner"] = owner
        area_sqm = pos_float(raw_p.get("Shape__Area"))
        if area_sqm is not None:
            props["acres"] = round(area_sqm / SQM_PER_ACRE, 2)
        county = clean_str(raw_p.get("COUNTYNAME"))
        if county:
            c_title = county.title()
            props["county"] = c_title if "county" in c_title.lower() else f"{c_title} County"
        pclass = clean_str(raw_p.get("PARCELCLAS"))
        if pclass:
            props["owner_type"] = pclass.title()
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 42.05:
            return "us-ia-nw" if lon < -93.60 else "us-ia-ne"
        return "us-ia-sw" if lon < -93.50 else "us-ia-se"

    return stream_arcgis_rest_to_pmtiles(
        region="us-ia",
        query_url=IA_PARCELS_QUERY_URL,
        out_fields="COUNTYNAME,STATEPARID,PARCELNUMB,PARCELCLAS,DEEDHOLDER,Shape__Area",
        chunk_names={
            "us-ia-nw": "Iowa (Northwest / Sioux City & Fort Dodge)",
            "us-ia-ne": "Iowa (Northeast / Waterloo & Dubuque)",
            "us-ia-sw": "Iowa (Southwest / Des Moines West & Council Bluffs)",
            "us-ia-se": "Iowa (Southeast / Cedar Rapids, Iowa City & Quad Cities)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Iowa Geodata (Statewide Parcels)",
        license_name="Iowa Open Data (Public Domain)",
        attribution="Iowa Geodata / State of Iowa (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=14,
    )


def build_washington(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Washington Statewide Current Parcels 2026 (Public Domain) in 6 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PARCEL_ID_NR")) or clean_str(raw_p.get("ORIG_PARCEL_ID"))
        if pid:
            props["pid"] = pid
        area_sqft = pos_float(raw_p.get("Shape__Area"))
        if area_sqft is not None:
            props["acres"] = round(area_sqft / SQFT_PER_ACRE, 2)
        addr = clean_str(raw_p.get("SITUS_ADDRESS"))
        city = clean_str(raw_p.get("SITUS_CITY_NM"))
        if addr and city:
            props["address"] = f"{addr}, {city}, WA"
        elif addr:
            props["address"] = addr
        fips = clean_str(raw_p.get("FIPS_NR")).zfill(3)
        cname = WA_COUNTY_FIPS_MAP.get(fips)
        if cname:
            props["county"] = f"{cname} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon >= -119.50:
            return "us-wa-east"
        if lon >= -121.30:
            return "us-wa-central"
        if lat >= 47.78:
            return "us-wa-nw"
        if lat >= 47.30:
            return "us-wa-king"
        if lat >= 46.85:
            return "us-wa-pierce"
        return "us-wa-sw"

    return stream_arcgis_rest_to_pmtiles(
        region="us-wa",
        query_url=WA_PARCELS_QUERY_URL,
        out_fields="FIPS_NR,PARCEL_ID_NR,ORIG_PARCEL_ID,SITUS_ADDRESS,SITUS_CITY_NM,Shape__Area",
        chunk_names={
            "us-wa-nw": "Washington (Northwest / Snohomish, Whatcom & Olympic Peninsula)",
            "us-wa-king": "Washington (King County / Seattle Metro)",
            "us-wa-pierce": "Washington (Pierce, Kitsap & Thurston)",
            "us-wa-sw": "Washington (Southwest / Vancouver & Columbia Gorge)",
            "us-wa-central": "Washington (Central / Yakima, Wenatchee & Okanagan)",
            "us-wa-east": "Washington (Eastern / Spokane & Tri-Cities)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="WA GeoServices / WaTech (Current Parcels 2026)",
        license_name="Washington Open Data (Public Domain)",
        attribution="WA GeoServices / WaTech Geospatial Program Office (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=14,
        valid_bbox=(-125.0, 45.4, -116.5, 49.1),
    )


def build_tennessee(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Tennessee Property Boundaries Public Use (Public Domain, with owner names) in 5 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PARCELID")) or clean_str(raw_p.get("GISLINK"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OWNER"))
        owner2 = clean_str(raw_p.get("OWNER2"))
        if owner and owner2 and owner2.lower() not in owner.lower():
            props["owner"] = f"{owner} / {owner2}"
        elif owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("DEEDAC"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("ADDRESS"))
        county = clean_str(raw_p.get("COUNTY_NAME"))
        if addr:
            props["address"] = addr
        if county:
            c_title = county.title()
            props["county"] = c_title if "county" in c_title.lower() else f"{c_title} County"
        ptype = clean_str(raw_p.get("PARCEL_TYPE"))
        if ptype:
            props["owner_type"] = ptype
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -88.20:
            return "us-tn-west"
        if lon < -86.65:
            return "us-tn-nashville"
        if lon < -85.15:
            return "us-tn-middle-east"
        if lon < -83.55:
            return "us-tn-knoxville"
        return "us-tn-east"

    return stream_arcgis_rest_to_pmtiles(
        region="us-tn",
        query_url=TN_PARCELS_QUERY_URL,
        out_fields="PARCELID,GISLINK,OWNER,OWNER2,ADDRESS,DEEDAC,COUNTY_NAME,PARCEL_TYPE",
        chunk_names={
            "us-tn-west": "Tennessee (West / Memphis & Jackson)",
            "us-tn-nashville": "Tennessee (Middle West / Nashville & Clarksville)",
            "us-tn-middle-east": "Tennessee (Middle East / Murfreesboro & Chattanooga)",
            "us-tn-knoxville": "Tennessee (East Central / Knoxville & Oak Ridge)",
            "us-tn-east": "Tennessee (Upper East / Tri-Cities & Smoky Mountains)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="TN STS GIS (Property Boundaries Public Use)",
        license_name="Tennessee Open Data (Public Domain)",
        attribution="Tennessee Strategic Technology Solutions GIS (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=14,
        valid_bbox=(-90.4, 34.9, -81.5, 36.75),
    )


def build_nebraska(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Nebraska Statewide Parcels (NebraskaMap, Public Domain) in 3 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("State_PID")) or clean_str(raw_p.get("Parcel_ID"))
        if pid:
            props["pid"] = pid
        acres = pos_float(raw_p.get("GIS_Acres")) or pos_float(raw_p.get("Acres_Deeded"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("Situs_Address")) or clean_str(raw_p.get("Ph_Full_Address"))
        city = clean_str(raw_p.get("Ph_City"))
        if addr and city:
            props["address"] = f"{addr}, {city.title()}, NE"
        elif addr:
            props["address"] = addr
        if city:
            props["county"] = city.title()
        otype = clean_str(raw_p.get("Ownership_Type"))
        if otype:
            props["owner_type"] = otype
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -99.50:
            return "us-ne-west"
        if lon < -97.00:
            return "us-ne-central"
        return "us-ne-east"

    return stream_arcgis_rest_to_pmtiles(
        region="us-ne",
        query_url=NE_PARCELS_QUERY_URL,
        out_fields="State_PID,Parcel_ID,Situs_Address,Ph_Full_Address,Ph_City,GIS_Acres,Acres_Deeded,Ownership_Type",
        chunk_names={
            "us-ne-west": "Nebraska (Western Panhandle & Sandhills)",
            "us-ne-central": "Nebraska (Central / Grand Island & Kearney)",
            "us-ne-east": "Nebraska (Eastern / Omaha & Lincoln)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="NebraskaMap / OCIO (Statewide Parcels)",
        license_name="Nebraska Open Data (Public Domain)",
        attribution="NebraskaMap / State of Nebraska OCIO (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=14,
        valid_bbox=(-104.2, 39.9, -95.2, 43.1),
    )


def build_north_carolina(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build North Carolina OneMap Statewide Parcels (Public Domain, with owner names) in 8 chunks."""
    gdb_path = ensure_unzipped_gdb(
        NC_FGDB_ZIP_URL, work_dir / "us-nc.zip", work_dir / "us-nc-raw"
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("parno")) or clean_str(raw_p.get("altparno"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("ownname"))
        owner2 = clean_str(raw_p.get("ownname2"))
        if owner and owner2 and owner2.lower() not in owner.lower():
            props["owner"] = f"{owner} / {owner2}"
        elif owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("gisacres"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("siteadd"))
        city = clean_str(raw_p.get("scity"))
        if addr and city:
            props["address"] = f"{addr}, {city.title()}, NC"
        elif addr:
            props["address"] = addr
        county = clean_str(raw_p.get("cntyname"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        use = clean_str(raw_p.get("parusedesc"))
        if use:
            props["owner_type"] = use
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -80.90:
            return "us-nc-mountains" if lat >= 35.45 else "us-nc-sw"
        if lon < -79.40:
            return "us-nc-triad" if lat >= 35.55 else "us-nc-charlotte"
        if lon < -77.90:
            return "us-nc-north-central" if lat >= 35.75 else "us-nc-south-central"
        return "us-nc-northeast" if lat >= 35.45 else "us-nc-southeast"

    return stream_ogr_to_pmtiles(
        region="us-nc",
        src_path=gdb_path,
        layer="nc_parcels_poly",
        select_fields=[
            "parno", "altparno", "ownname", "ownname2", "gisacres",
            "siteadd", "scity", "cntyname", "parusedesc",
        ],
        chunk_names={
            "us-nc-mountains": "North Carolina (Mountains / Asheville & Boone)",
            "us-nc-sw": "North Carolina (Southwest Foothills)",
            "us-nc-triad": "North Carolina (Piedmont Triad / Winston-Salem & Greensboro)",
            "us-nc-charlotte": "North Carolina (Charlotte Metro)",
            "us-nc-north-central": "North Carolina (North Central / Raleigh & Durham)",
            "us-nc-south-central": "North Carolina (South Central / Fayetteville & Sandhills)",
            "us-nc-northeast": "North Carolina (Northeast & Outer Banks)",
            "us-nc-southeast": "North Carolina (Southeast / Wilmington & Crystal Coast)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="NC OneMap (Statewide Parcels)",
        license_name="North Carolina Open Data (Public Domain)",
        attribution="NC OneMap / NC Center for Geographic Information and Analysis (Public Domain)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )


def build_colorado(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Colorado Public Parcels (open counties only: 44 of 64, with owner names) in 5 chunks."""
    gdb_path = ensure_unzipped_gdb(
        CO_FGDB_ZIP_URL, work_dir / "us-co.zip", work_dir / "us-co-raw"
    )
    # The composite layer omits Kit Carson County, which is published only as its
    # own layer in the same FGDB; merge it in so every open county is included.
    merged = work_dir / "us-co-merged.gpkg"
    if merged.exists():
        merged.unlink()
    subprocess.run(
        ["ogr2ogr", "-f", "GPKG", str(merged), str(gdb_path), "Colorado_Public_Parcel_Composite",
         "-nln", "co_parcels", "-nlt", "PROMOTE_TO_MULTI"],
        check=True, capture_output=True, text=True,
    )
    subprocess.run(
        ["ogr2ogr", "-f", "GPKG", "-update", "-append", str(merged), str(gdb_path), "KitCarson",
         "-nln", "co_parcels"],
        check=True, capture_output=True, text=True,
    )

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("parcel_id")) or clean_str(raw_p.get("account"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("owner"))
        owner2 = clean_str(raw_p.get("owner2"))
        if owner and owner2 and owner2.lower() not in owner.lower():
            props["owner"] = f"{owner} / {owner2}"
        elif owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("landAcres"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("situsAdd"))
        city = clean_str(raw_p.get("sitAddCty"))
        if addr and city:
            props["address"] = f"{addr}, {city.title()}, CO"
        elif addr:
            props["address"] = addr
        county = clean_str(raw_p.get("countyName"))
        if county:
            props["county"] = county if county.lower().endswith(("county", "city")) else f"{county} County"
        use = clean_str(raw_p.get("landUseDsc"))
        if use:
            props["owner_type"] = use
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -106.60:
            return "us-co-west"
        if lat >= 39.75:
            return "us-co-north-central" if lon < -104.60 else "us-co-northeast"
        if lon < -104.60:
            return "us-co-south-central"
        return "us-co-front-range-south"

    entries = stream_ogr_to_pmtiles(
        region="us-co",
        src_path=merged,
        layer="co_parcels",
        select_fields=[
            "parcel_id", "account", "owner", "owner2", "landAcres", "situsAdd",
            "sitAddCty", "countyName", "landUseDsc",
        ],
        chunk_names={
            "us-co-west": "Colorado (Open Counties — Western Slope)",
            "us-co-north-central": "Colorado (Open Counties — North Central Mountains)",
            "us-co-northeast": "Colorado (Open Counties — Denver Metro & Northeast)",
            "us-co-south-central": "Colorado (Open Counties — South Central & San Luis Valley)",
            "us-co-front-range-south": "Colorado (Open Counties — Southeast & Southern Front Range)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Colorado Governor's Office of Information Technology (Public Parcels, Open Counties)",
        license_name="Colorado Public Data (State of Colorado, provided as-is)",
        attribution="State of Colorado Governor's Office of Information Technology (OIT GIS)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
    )
    if merged.exists():
        merged.unlink()
    return entries


def build_mississippi(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Mississippi MDEQ Statewide Parcels August 2024 (Public Data, with owner names) in 4 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PARNO")) or clean_str(raw_p.get("PPIN"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OWNNAME"))
        if owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("GISACRES")) or pos_float(raw_p.get("TAXACRES"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("SITEADD"))
        city = clean_str(raw_p.get("SCITY"))
        if addr and city:
            props["address"] = f"{addr}, {city.title()}, MS"
        elif addr:
            props["address"] = addr
        county = clean_str(raw_p.get("CNTYNAME"))
        if county:
            c_title = county.title()
            props["county"] = c_title if "county" in c_title.lower() else f"{c_title} County"
        status = clean_str(raw_p.get("TAXSTATUS"))
        if status:
            props["owner_type"] = f"Tax status {status}"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 33.60:
            return "us-ms-north"
        if lat >= 32.20:
            return "us-ms-central"
        return "us-ms-southwest" if lon < -89.45 else "us-ms-southeast"

    return stream_arcgis_rest_to_pmtiles(
        region="us-ms",
        query_url=MS_PARCELS_QUERY_URLS[0],
        extra_query_urls=MS_PARCELS_QUERY_URLS[1:],
        out_fields="PARNO,PPIN,OWNNAME,SITEADD,SCITY,GISACRES,TAXACRES,CNTYNAME,TAXSTATUS",
        chunk_names={
            "us-ms-north": "Mississippi (North / Tupelo, Oxford & Southaven)",
            "us-ms-central": "Mississippi (Central / Jackson & Meridian)",
            "us-ms-southwest": "Mississippi (Southwest / Natchez & Vicksburg)",
            "us-ms-southeast": "Mississippi (Southeast / Gulf Coast & Hattiesburg)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Mississippi Department of Environmental Quality (MDEQ Statewide Parcels August 2024)",
        license_name="Mississippi Public GIS Data (Public Records)",
        attribution="Mississippi Department of Environmental Quality / MARIS (Public Data)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=12,
        oid_field="FID",
        valid_bbox=(-91.75, 30.10, -88.05, 35.05),
    )


def build_maryland(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Maryland iMAP Parcel Boundaries / MDProperty View (Public Data) in 4 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("ACCTID"))
        if pid:
            props["pid"] = pid
        acres = pos_float(raw_p.get("ACRES")) or pos_float(raw_p.get("POLYACRES"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("ADDRESS"))
        city = clean_str(raw_p.get("CITY"))
        if addr and city:
            props["address"] = f"{addr}, {city.title()}, MD"
        elif addr:
            props["address"] = addr
        jurs = clean_str(raw_p.get("JURSCODE")).upper()
        if jurs:
            props["county"] = MD_JURS_MAP.get(jurs, jurs)
        use = clean_str(raw_p.get("DESCLU"))
        if use:
            props["owner_type"] = use
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -77.45:
            return "us-md-west"
        if lon < -76.75:
            return "us-md-central"
        if lon < -76.15:
            return "us-md-chesapeake-west"
        return "us-md-eastern-shore"

    return stream_arcgis_rest_to_pmtiles(
        region="us-md",
        query_url=MD_PARCELS_QUERY_URL,
        out_fields="ACCTID,ADDRESS,CITY,ACRES,POLYACRES,JURSCODE,DESCLU",
        chunk_names={
            "us-md-west": "Maryland (Western / Hagerstown, Cumberland & Frederick)",
            "us-md-central": "Maryland (Central / Montgomery, Howard & Baltimore)",
            "us-md-chesapeake-west": "Maryland (Southern & Chesapeake West Shore)",
            "us-md-eastern-shore": "Maryland (Eastern Shore)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Maryland iMAP / MDP / SDAT (Parcel Boundaries, MDProperty View)",
        license_name="Maryland Open Data (Public Data)",
        attribution="Maryland iMAP, Maryland Department of Planning & SDAT (Public Data)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=1000,
        workers=14,
        valid_bbox=(-79.55, 37.85, -74.95, 39.75),
    )


def build_ohio(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Ohio Statewide Parcels Public View (OGRIP, Public Data) in 8 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("StateParcelID")) or clean_str(raw_p.get("LocalParcelID"))
        if pid:
            props["pid"] = pid
        acres = pos_float(raw_p.get("LandArea"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        addr = clean_str(raw_p.get("SitusAddressAll"))
        if addr:
            props["address"] = addr
        county = clean_str(raw_p.get("County"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        luc = clean_str(raw_p.get("StateLUC"))
        if luc:
            props["owner_type"] = luc
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 40.85:
            if lon < -83.35:
                return "us-oh-northwest"
            if lon < -82.05:
                return "us-oh-north-central"
            return "us-oh-northeast"
        if lat >= 39.75:
            if lon < -83.30:
                return "us-oh-west-central"
            if lon < -81.90:
                return "us-oh-central"
            return "us-oh-east-central"
        return "us-oh-southwest" if lon < -83.30 else "us-oh-southeast"

    return stream_arcgis_rest_to_pmtiles(
        region="us-oh",
        query_url=OH_PARCELS_QUERY_URL,
        out_fields="County,LocalParcelID,StateParcelID,StateLUC,SitusAddressAll,LandArea",
        chunk_names={
            "us-oh-northwest": "Ohio (Northwest / Toledo)",
            "us-oh-north-central": "Ohio (North Central / Lake Erie & Sandusky)",
            "us-oh-northeast": "Ohio (Northeast / Cleveland, Akron & Youngstown)",
            "us-oh-west-central": "Ohio (West Central / Dayton)",
            "us-oh-central": "Ohio (Central / Columbus)",
            "us-oh-east-central": "Ohio (East Central / Canton & Appalachian Foothills)",
            "us-oh-southwest": "Ohio (Southwest / Cincinnati)",
            "us-oh-southeast": "Ohio (Southeast / Appalachian Ohio)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Ohio Geographically Referenced Information Program (OGRIP Statewide Parcels)",
        license_name="Ohio Public Data (State of Ohio, provided as-is)",
        attribution="State of Ohio / OGRIP (Public Data)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=14,
        valid_bbox=(-85.0, 38.3, -80.4, 42.4),
    )


def build_minnesota(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Minnesota Opt-In Open Data County Parcels (60 of 87 counties, with owner names) in 5 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("state_pin")) or clean_str(raw_p.get("county_pin"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("owner_name"))
        owner2 = clean_str(raw_p.get("owner_more"))
        if owner and owner2 and owner2.lower() not in owner.lower():
            props["owner"] = f"{owner} / {owner2}"
        elif owner:
            props["owner"] = owner
        acres = pos_float(raw_p.get("acres_poly")) or pos_float(raw_p.get("acres_deed"))
        if acres is not None:
            props["acres"] = round(acres, 2)
        num = clean_str(raw_p.get("anumber"))
        if num.endswith(".0"):
            num = num[:-2]
        street = " ".join(
            x for x in (
                clean_str(raw_p.get("st_pre_dir")),
                clean_str(raw_p.get("st_name")),
                clean_str(raw_p.get("st_pos_typ")),
                clean_str(raw_p.get("st_pos_dir")),
            ) if x
        )
        addr = " ".join(x for x in (num if num != "0" else "", street) if x)
        city = clean_str(raw_p.get("ctu_name"))
        if addr and city:
            props["address"] = f"{addr}, {city}, MN"
        elif addr:
            props["address"] = addr
        county = clean_str(raw_p.get("co_name"))
        if county:
            props["county"] = county if "county" in county.lower() else f"{county} County"
        use = clean_str(raw_p.get("useclass1"))
        if use:
            props["owner_type"] = use
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat >= 46.80:
            return "us-mn-north"
        if lat >= 45.55:
            return "us-mn-central"
        if lon < -94.30:
            return "us-mn-southwest"
        if lon < -92.75:
            return "us-mn-metro"
        return "us-mn-southeast"

    return stream_arcgis_rest_to_pmtiles(
        region="us-mn",
        query_url=MN_PARCELS_QUERY_URL,
        out_fields=(
            "state_pin,county_pin,owner_name,owner_more,acres_poly,acres_deed,"
            "anumber,st_pre_dir,st_name,st_pos_typ,st_pos_dir,ctu_name,co_name,useclass1"
        ),
        chunk_names={
            "us-mn-north": "Minnesota (Open Counties — North / Duluth, Bemidji & Iron Range)",
            "us-mn-central": "Minnesota (Open Counties — Central / St. Cloud & Brainerd Lakes)",
            "us-mn-metro": "Minnesota (Open Counties — Twin Cities Metro)",
            "us-mn-southwest": "Minnesota (Open Counties — Southwest)",
            "us-mn-southeast": "Minnesota (Open Counties — Southeast / Rochester & Mississippi Bluffs)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Minnesota Geospatial Commons (Parcels Compiled from Opt-In Open Data Counties)",
        license_name="Minnesota Open Data (Public Domain)",
        attribution="Minnesota Geospatial Commons / MnGeo (Open Data)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=12,
        oid_field="objectid",
        valid_bbox=(-97.30, 43.40, -89.40, 49.45),
    )


FL_PAR_BASE_URL = (
    "https://floridarevenue.com/property/dataportal/Documents/"
    "PTO%20Data%20Portal/Map%20Data/2026F/2026F%20PAR"
)
# FDOR county file stems (2026 preliminary PAR shapefiles, one zip per county).
# The Miami-Dade / St. Johns condo files are attribute-only DBF tables and are
# not included.
FL_PAR_COUNTIES = [
    "alachua", "baker", "bay", "bradford", "brevard", "broward", "calhoun",
    "charlotte", "citrus", "clay", "collier", "columbia", "desoto", "dixie",
    "duval", "escambia", "flagler", "franklin", "gadsden", "gilchrist",
    "glades", "gulf", "hamilton", "hardee", "hendry", "hernando", "highlands",
    "hillsborough", "holmes", "indianriver", "jackson", "jefferson",
    "lafayette", "lake", "lee", "leon", "levy", "liberty", "madison",
    "manatee", "marion", "martin", "miamidade", "monroe", "nassau",
    "okaloosa", "okeechobee", "orange", "osceola", "palmbeach", "pasco",
    "pinellas", "polk", "putnam", "santarosa", "sarasota", "seminole",
    "stjohns", "stlucie", "sumter", "suwannee", "taylor", "union", "volusia",
    "wakulla", "walton", "washington",
]


def build_florida(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Florida Statewide Cadastral (FDOR 2026 PAR county shapefiles, with owner names) in 13 chunks.

    Uses the Florida Department of Revenue Property Tax Oversight bulk county
    PAR shapefile zips (parcel polygons joined with the NAL roll). The hosted
    Florida GIO ArcGIS REST copy of the same data paginates far too slowly
    (~5 hours for 10.9M parcels).
    """

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("PARCEL_ID")) or clean_str(raw_p.get("PARCELNO"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OWN_NAME"))
        if owner:
            props["owner"] = owner
        # FDOR PAR shapefiles carry land area in square feet (no Shape__Area)
        sqft = pos_float(raw_p.get("LND_SQFOOT"))
        if sqft is not None:
            props["acres"] = round(sqft / 43560.0, 2)
        addr = clean_str(raw_p.get("PHY_ADDR1"))
        city = clean_str(raw_p.get("PHY_CITY"))
        if addr and city:
            props["address"] = f"{addr}, {city.title()}, FL"
        elif addr:
            props["address"] = addr
        try:
            cname = FL_COUNTY_MAP.get(int(raw_p.get("CO_NO")))
        except (TypeError, ValueError):
            cname = None
        if cname:
            props["county"] = f"{cname} County"
        uc = clean_str(raw_p.get("DOR_UC"))
        if uc:
            props["owner_type"] = f"DOR use code {uc}"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -84.85 and lat >= 29.40:
            if lon < -86.60:
                return "us-fl-panhandle-west"
            return "us-fl-panhandle-central" if lon < -85.45 else "us-fl-panhandle-east"
        if lat >= 29.40:
            if lon < -82.60:
                return "us-fl-north-central"
            return "us-fl-northeast-south" if lat < 30.15 else "us-fl-northeast"
        if lat >= 28.00:
            if lon < -82.30:
                return "us-fl-tampa-north"
            if lon < -81.35:
                return "us-fl-central"
            return "us-fl-east-central"
        if lat >= 26.95:
            return "us-fl-southwest" if lon < -81.55 else "us-fl-southeast-north"
        return "us-fl-southwest-south" if lon < -81.30 else "us-fl-southeast"

    chunk_names = {
            "us-fl-panhandle-west": "Florida (Western Panhandle / Pensacola)",
            "us-fl-panhandle-central": "Florida (Central Panhandle / Fort Walton Beach)",
            "us-fl-panhandle-east": "Florida (Eastern Panhandle / Tallahassee)",
            "us-fl-north-central": "Florida (North Central / Gainesville & Ocala)",
            "us-fl-northeast": "Florida (Northeast / Jacksonville)",
            "us-fl-northeast-south": "Florida (Northeast / St. Augustine & Palm Coast)",
            "us-fl-tampa-north": "Florida (Tampa Bay / Pinellas, Pasco & Hernando)",
            "us-fl-central": "Florida (Central / Orlando, Lakeland & Polk)",
            "us-fl-east-central": "Florida (East Central / Daytona, Space Coast & Treasure Coast)",
            "us-fl-southwest": "Florida (Southwest / Sarasota & Manatee)",
            "us-fl-southwest-south": "Florida (Southwest / Fort Myers & Naples)",
            "us-fl-southeast-north": "Florida (Southeast / Palm Beach)",
            "us-fl-southeast": "Florida (Southeast / Broward, Miami-Dade & Keys)",
        }

    fl_dir = work_dir / "fl-par"
    fl_dir.mkdir(parents=True, exist_ok=True)
    shp_paths: list[pathlib.Path] = []
    for county in FL_PAR_COUNTIES:
        fname = f"{county}_2026Ppar.zip"
        shp = ensure_unzipped_shp(
            f"{FL_PAR_BASE_URL}/{fname}",
            fl_dir / fname,
            fl_dir / county,
        )
        shp_paths.append(shp)
    log(f"us-fl: {len(shp_paths)} county PAR shapefiles ready")

    chunks: dict[str, dict[str, Any]] = {
        cid: {
            "name": cname,
            "path": work_dir / f"{cid}.geojsonseq",
            "count": 0,
            "bbox": [float("inf"), float("inf"), float("-inf"), float("-inf")],
        }
        for cid, cname in chunk_names.items()
    }
    writers = {cid: open(c["path"], "w", encoding="utf-8") for cid, c in chunks.items()}
    total_written = 0
    valid_bbox = (-87.70, 24.40, -79.90, 31.10)
    try:
        for shp in shp_paths:
            cmd = [
                "ogr2ogr", "-f", "GeoJSONSeq", "-t_srs", "EPSG:4326", "-dim", "XY",
                "-skipfailures", "-lco", "COORDINATE_PRECISION=6",
                "-select", "PARCEL_ID,PARCELNO,OWN_NAME,PHY_ADDR1,PHY_CITY,CO_NO,DOR_UC,LND_SQFOOT",
                "/vsistdout/", str(shp),
            ]
            proc = subprocess.Popen(
                cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1 << 20
            )
            assert proc.stdout is not None and proc.stderr is not None
            county_written = 0
            for line in proc.stdout:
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
                if (
                    bb[0] < valid_bbox[0] or bb[2] > valid_bbox[2]
                    or bb[1] < valid_bbox[1] or bb[3] > valid_bbox[3]
                ):
                    continue
                props = normalize(feat.get("properties") or {})
                props["region"] = "us-fl"
                cid = pick_chunk((bb[0] + bb[2]) / 2.0, (bb[1] + bb[3]) / 2.0)
                c = chunks[cid]
                c["count"] += 1
                b = c["bbox"]
                b[0] = min(b[0], bb[0])
                b[1] = min(b[1], bb[1])
                b[2] = max(b[2], bb[2])
                b[3] = max(b[3], bb[3])
                writers[cid].write(
                    json.dumps({"type": "Feature", "geometry": geom, "properties": props}, separators=(",", ":")) + "\n"
                )
                county_written += 1
            stderr_txt = proc.stderr.read()
            rc = proc.wait()
            if rc != 0:
                raise RuntimeError(f"ogr2ogr failed for {shp.name} (rc={rc}):\n{stderr_txt[-2000:]}")
            total_written += county_written
            log(f"  us-fl {shp.stem}: {county_written:,} parcels (total {total_written:,})")
            # Free disk: drop this county's extracted shapefile and zip.
            shutil.rmtree(shp.parent, ignore_errors=True)
            zip_path = fl_dir / f"{shp.stem}.zip"
            if zip_path.exists():
                zip_path.unlink()
    finally:
        for w in writers.values():
            w.close()
    log(f"Streamed {total_written:,} parcels for us-fl into {len(chunks)} chunks")

    def _tile_one(cid: str) -> dict[str, Any] | None:
        c = chunks[cid]
        if c["count"] == 0:
            if c["path"].exists():
                c["path"].unlink()
            return None
        kept, removed = dedupe_identical_geometries(c["path"])
        if removed:
            log(f"  {cid}: dropped {removed:,} features with duplicate geometry")
        c["count"] = kept
        log(f"  {cid}: {c['count']:,} parcels, bounds={[round(x, 3) for x in c['bbox']]}")
        pm_path = out_dir / f"{cid}.pmtiles"
        run_tippecanoe(
            c["path"],
            pm_path,
            name=f"Atlix Parcels - {c['name']}",
            description=f"Private property parcel boundaries for {c['name']}",
            attribution="Florida Department of Revenue Property Tax Oversight & county property appraisers",
        )
        if c["path"].exists():
            c["path"].unlink()
        return make_pack_entry(
            pack_id=cid,
            region="us-fl",
            name=c["name"],
            pmtiles_path=pm_path,
            bounds=c["bbox"],
            parcel_count=c["count"],
            has_owner=True,
            source="Florida Department of Revenue / Florida GIO (Statewide Cadastral 2026)",
            license_name="Florida Public Records (Public Data)",
            repo=repo,
            release_tag=release_tag,
        )

    entries: list[dict[str, Any]] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        for entry in ex.map(_tile_one, list(chunks.keys())):
            if entry is not None:
                entries.append(entry)
    shutil.rmtree(fl_dir, ignore_errors=True)
    return entries


def build_texas(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict[str, Any]]:
    """Build Texas StratMap Land Parcels (TxGIO, hosted statewide copy, with owner names) in 16 chunks."""

    def normalize(raw_p: dict[str, Any]) -> dict[str, Any]:
        props: dict[str, Any] = {}
        pid = clean_str(raw_p.get("Prop_ID")) or clean_str(raw_p.get("GEO_ID"))
        if pid:
            props["pid"] = pid
        owner = clean_str(raw_p.get("OWNER_NAME"))
        if owner:
            props["owner"] = owner
        unit = (clean_str(raw_p.get("GIS_AREA_UNIT")) or "").lower()
        gis_area = pos_float(raw_p.get("GIS_AREA"))
        legal_unit = (clean_str(raw_p.get("LGL_AREA_UNIT")) or "").lower()
        legal_area = pos_float(raw_p.get("LEGAL_AREA"))
        if gis_area is not None and unit.startswith("acre"):
            props["acres"] = round(gis_area, 2)
        elif legal_area is not None and legal_unit.startswith("acre"):
            props["acres"] = round(legal_area, 2)
        addr = clean_str(raw_p.get("SITUS_ADDR"))
        if addr:
            props["address"] = " ".join(addr.split())
        county = clean_str(raw_p.get("COUNTY"))
        if county and county.replace(" ", "").isalpha() and len(county) > 3 and county.upper() not in {
            "GGG", "GHT", "GTR", "KINGCAD",
        }:
            props["county"] = f"{county.title()} County"
        return props

    def pick_chunk(lon: float, lat: float) -> str:
        if lat < 31.08:
            if lon < -98.615:
                return "us-tx-southwest"
            if lon < -98.133:
                return "us-tx-south-central-west"
            if lon < -96.941:
                return "us-tx-gulf-south" if lat < 29.959 else "us-tx-austin"
            if lon < -95.582:
                if lat < 29.101:
                    return "us-tx-gulf-central"
                return "us-tx-houston-west" if lat < 30.148 else "us-tx-east-central-west"
            if lat < 30.148:
                return "us-tx-houston-central" if lon < -95.299 else "us-tx-houston-east"
            if lat < 32.544:
                return "us-tx-east-central-west" if lon < -95.426 else "us-tx-east"
            return "us-tx-dallas-west" if lon < -96.607 else "us-tx-northeast"
        if lon < -101.884:
            return "us-tx-west"
        if lon < -98.495:
            return "us-tx-north-central-west"
        if lon < -96.941:
            return "us-tx-fort-worth-south" if lat < 32.741 else "us-tx-fort-worth-north"
        if lat < 32.544:
            return "us-tx-east-central-west" if lon < -95.426 else "us-tx-east"
        return "us-tx-dallas-west" if lon < -96.607 else "us-tx-northeast"

    return stream_arcgis_rest_to_pmtiles(
        region="us-tx",
        query_url=TX_PARCELS_QUERY_URL,
        out_fields=(
            "Prop_ID,GEO_ID,OWNER_NAME,GIS_AREA,GIS_AREA_UNIT,LEGAL_AREA,"
            "LGL_AREA_UNIT,SITUS_ADDR,COUNTY"
        ),
        chunk_names={
            "us-tx-southwest": "Texas (Southwest / San Antonio West & Laredo)",
            "us-tx-south-central-west": "Texas (South Central / San Antonio East & Valley West)",
            "us-tx-gulf-south": "Texas (Gulf Coast South / Corpus Christi & Rio Grande Valley)",
            "us-tx-austin": "Texas (Central / Austin & Williamson)",
            "us-tx-west": "Texas (West / El Paso, Permian Basin & Panhandle West)",
            "us-tx-north-central-west": "Texas (North Central West / Abilene, San Angelo & Panhandle East)",
            "us-tx-fort-worth-south": "Texas (Fort Worth South & Waco)",
            "us-tx-fort-worth-north": "Texas (Fort Worth North & Denton West)",
            "us-tx-gulf-central": "Texas (Gulf Coast / Brazoria West)",
            "us-tx-houston-west": "Texas (Houston West / Fort Bend)",
            "us-tx-houston-central": "Texas (Houston Central & Brazoria)",
            "us-tx-houston-east": "Texas (Houston East / Galveston & Beaumont)",
            "us-tx-east-central-west": "Texas (East Central / Montgomery, Brazos & East of Dallas South)",
            "us-tx-east": "Texas (East / Tyler, Lufkin & Liberty)",
            "us-tx-dallas-west": "Texas (Dallas West, Collin & Denton East)",
            "us-tx-northeast": "Texas (Northeast / Dallas East & Texarkana)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=True,
        source_name="Texas Geographic Information Office (TxGIO) StratMap Land Parcels",
        license_name="Public Data (TxGIO StratMap, CC0)",
        attribution="Texas Geographic Information Office (TxGIO) StratMap & county appraisal districts",
        dedupe_geometries=True,
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=12,
        valid_bbox=(-106.70, 25.80, -93.50, 36.55),
    )



NS_PARCELS_QUERY_URL = (
    "https://nsgiwa2.novascotia.ca/arcgis/rest/services/PLAN/PLAN_NSPRD_WM84/MapServer/0/query"
)
PE_PARCELS_QUERY_URL = (
    "https://gis.princeedwardisland.ca/server/rest/services/property_parcels/MapServer/0/query"
)


def build_nova_scotia(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict]:
    """Nova Scotia Property Records Database (Service Nova Scotia, NSPRD)."""
    def normalize(props: dict) -> dict | None:
        src_id = str(props.get("SOURCE_ID") or "").strip().upper()
        if src_id == "ROAD_SEG":
            return None
        pid = clean_str(props.get("PID"))
        if not pid:
            return None
        out: dict = {"pid": pid}
        area_sqm = props.get("SHAPE.AREA")
        if area_sqm is not None:
            try:
                sqm = float(area_sqm)
                if sqm > 0:
                    out["acres"] = round(sqm / 4046.8564224, 3)
            except (TypeError, ValueError):
                pass
        return out

    def pick_chunk(lon: float, lat: float) -> str:
        if lon < -64.0:
            return "ca-ns-west"
        if lon < -62.0:
            return "ca-ns-central"
        return "ca-ns-east"

    return stream_arcgis_rest_to_pmtiles(
        region="ca-ns",
        query_url=NS_PARCELS_QUERY_URL,
        out_fields="PID,SOURCE_ID,SHAPE.AREA",
        chunk_names={
            "ca-ns-west": "Nova Scotia (West / Annapolis Valley & South Shore)",
            "ca-ns-central": "Nova Scotia (Central / Halifax & Truro)",
            "ca-ns-east": "Nova Scotia (East / Pictou, Antigonish & Cape Breton)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Service Nova Scotia (NSPRD Property Parcels)",
        license_name="Public Map Service (Service Nova Scotia NSPRD)",
        attribution="Service Nova Scotia (NSPRD)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=8,
        valid_bbox=(-66.50, 43.30, -59.55, 47.15),
    )


def build_prince_edward_island(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict]:
    """Prince Edward Island Property Parcels (Government of PEI)."""
    def normalize(props: dict) -> dict | None:
        pid = clean_str(props.get("PID") or props.get("pid"))
        if not pid:
            return None
        out: dict = {"pid": pid}
        area_sqm = props.get("Shape.STArea()") or props.get("Shape_Area") or props.get("SHAPE.AREA")
        if area_sqm is not None:
            try:
                sqm = float(area_sqm)
                if sqm > 0:
                    out["acres"] = round(sqm / 4046.8564224, 3)
            except (TypeError, ValueError):
                pass
        return out

    return stream_arcgis_rest_to_pmtiles(
        region="ca-pe",
        query_url=PE_PARCELS_QUERY_URL,
        out_fields="PID,Shape.STArea()",
        chunk_names={"ca-pe": "Prince Edward Island"},
        chunk_fn=lambda lon, lat: "ca-pe",
        normalize_fn=normalize,
        has_owner=False,
        source_name="Government of Prince Edward Island (Property Parcels)",
        license_name="Public Map Service (Government of PEI)",
        attribution="Government of Prince Edward Island",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=6,
        valid_bbox=(-64.50, 45.90, -61.85, 47.15),
    )

MB_PARCELS_QUERY_URL = (
    "https://services.arcgis.com/mMUesHYPkXjaFGfS/arcgis/rest/services/ROLL_ENTRY/FeatureServer/0/query"
)


def build_manitoba(
    work_dir: pathlib.Path,
    out_dir: pathlib.Path,
    repo: str,
    release_tag: str,
) -> list[dict]:
    """Manitoba assessment roll parcels (Manitoba Government, ROLL_ENTRY)."""
    def normalize(props: dict) -> dict | None:
        roll = clean_str(props.get("Roll_No_Txt") or props.get("Roll_No"))
        if not roll:
            return None
        if roll.endswith(".000"):
            roll = roll[:-4]
        out: dict = {"pid": roll}
        area_sqm = props.get("Shape__Area")
        if area_sqm is not None:
            try:
                sqm = float(area_sqm)
                if sqm > 0:
                    out["acres"] = round(sqm / 4046.8564224, 3)
            except (TypeError, ValueError):
                pass
        return out

    def pick_chunk(lon: float, lat: float) -> str:
        return "ca-mb-south" if lat < 51.0 else "ca-mb-north"

    return stream_arcgis_rest_to_pmtiles(
        region="ca-mb",
        query_url=MB_PARCELS_QUERY_URL,
        out_fields="Roll_No_Txt,Shape__Area",
        chunk_names={
            "ca-mb-south": "Manitoba (South / Winnipeg & surrounding)",
            "ca-mb-north": "Manitoba (North)",
        },
        chunk_fn=pick_chunk,
        normalize_fn=normalize,
        has_owner=False,
        source_name="Manitoba Government (Assessment Roll Parcels)",
        license_name="Public Map Service (Manitoba Government)",
        attribution="Manitoba Government (ROLL_ENTRY)",
        work_dir=work_dir,
        out_dir=out_dir,
        repo=repo,
        release_tag=release_tag,
        page_size=2000,
        workers=6,
        valid_bbox=(-102.10, 48.95, -88.90, 60.05),
    )


BUILDERS = {
    "ca-bc": build_british_columbia,
    "ca-ns": build_nova_scotia,
    "ca-pe": build_prince_edward_island,
    "ca-mb": build_manitoba,
    "ca-nb": build_new_brunswick,
    "us-ar": build_arkansas,
    "us-de": build_delaware,
    "us-id": build_idaho,
    "us-ma": build_massachusetts,
    "us-me": build_maine,
    "us-mt": build_montana,
    "us-nd": build_north_dakota,
    "us-nh": build_new_hampshire,
    "us-nj": build_new_jersey,
    "us-vt": build_vermont,
    "us-wi": build_wisconsin,
    "us-ct": build_connecticut,
    "us-dc": build_district_of_columbia,
    "us-hi": build_hawaii,
    "us-in": build_indiana,
    "us-ny": build_new_york,
    "us-tn": build_tennessee,
    "us-ut": build_utah,
    "us-ia": build_iowa,
    "us-ne": build_nebraska,
    "us-va": build_virginia,
    "us-wa": build_washington,
    "us-wv": build_west_virginia,
    "us-nc": build_north_carolina,
    "us-co": build_colorado,
    "us-ms": build_mississippi,
    "us-md": build_maryland,
    "us-oh": build_ohio,
    "us-mn": build_minnesota,
    "us-fl": build_florida,
    "us-tx": build_texas,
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
    parser.add_argument(
        "--merge-index",
        type=pathlib.Path,
        default=None,
        help="Optional existing parcels-index.json whose packs will be preserved and merged",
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

    merged_by_id: dict[str, dict[str, Any]] = {}
    if args.merge_index and args.merge_index.exists():
        existing = json.loads(args.merge_index.read_text(encoding="utf-8"))
        for p in existing.get("packs", []):
            merged_by_id[p["id"]] = p
        log(f"Loaded {len(merged_by_id)} existing packs from {args.merge_index}")

    for region in args.regions:
        log(f"=== Building {region} ===")
        built = BUILDERS[region](work_dir, out_dir, args.repo, args.release_tag)
        for p in built:
            merged_by_id[p["id"]] = p

    packs = sorted(merged_by_id.values(), key=lambda p: p["id"])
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
