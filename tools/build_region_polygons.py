"""Build the offline GPS -> state/province boundary table used by lib/services/region_lookup.dart.

Source: Natural Earth 1:10m admin-1 "states, provinces (lakes)" (public domain),
  https://naciscdn.org/naturalearth/10m/cultural/ne_10m_admin_1_states_provinces_lakes.zip
Boundaries are simplified with Douglas-Peucker (tolerance 0.01 deg, ~1 km) and stored
as delta-encoded integer thousandths of a degree in a compact binary asset.

Binary format (little-endian):
  "ARPG" | uint16 version=1 | uint16 nRegions
  per region: char[2] code | uint16 nRings
  per ring:   uint32 nPoints | nPoints deltas (lon, lat)
  delta: int8 dLon, int8 dLat; if either is -128 -> followed by int16 dLon, int16 dLat;
         if either int16 is -32768 -> followed by int32 dLon, int32 dLat.
  Deltas are relative to the previous point (starting at 0,0), units 1/1000 degree.

Usage: python tools/build_region_polygons.py [--shp path] [--out assets/data/region_polygons.bin]
"""
import argparse, math, struct
from pathlib import Path
import shapefile

HERE = Path(__file__).resolve().parent


def dp(pts, tol):
    if len(pts) < 3:
        return pts
    (x1, y1), (x2, y2) = pts[0], pts[-1]
    dx, dy = x2 - x1, y2 - y1
    L = math.hypot(dx, dy)
    imax, dmax = 0, -1.0
    for i in range(1, len(pts) - 1):
        x, y = pts[i]
        d = abs(dy * x - dx * y + x2 * y1 - y2 * x1) / L if L > 0 else math.hypot(x - x1, y - y1)
        if d > dmax:
            imax, dmax = i, d
    if dmax > tol:
        return dp(pts[: imax + 1], tol)[:-1] + dp(pts[imax:], tol)
    return [pts[0], pts[-1]]


def encode_delta(dx, dy):
    if -127 <= dx <= 127 and -127 <= dy <= 127:
        return struct.pack("<bb", dx, dy)
    if -32767 <= dx <= 32767 and -32767 <= dy <= 32767:
        return struct.pack("<bbhh", -128, -128, dx, dy)
    return struct.pack("<bbhhii", -128, -128, -32768, -32768, dx, dy)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--shp", default=str(HERE / "region_data" / "ne_10m_admin_1_states_provinces_lakes.shp"))
    ap.add_argument("--out", default=str(HERE.parent / "assets" / "data" / "region_polygons.bin"))
    ap.add_argument("--tolerance", type=float, default=0.01)
    args = ap.parse_args()

    r = shapefile.Reader(args.shp)
    f = [x[0] for x in r.fields[1:]]
    regions = {}
    for sr in r.iterShapeRecords():
        rec = dict(zip(f, sr.record))
        if rec["adm0_a3"] not in ("USA", "CAN"):
            continue
        code = rec["iso_3166_2"].split("-")[1]
        shp = sr.shape
        parts = list(shp.parts) + [len(shp.points)]
        rings = []
        for a, b in zip(parts[:-1], parts[1:]):
            s = dp(shp.points[a:b], args.tolerance)
            if len(s) >= 4:
                rings.append([(round(x * 1000), round(y * 1000)) for x, y in s])
        regions.setdefault(code, []).extend(rings)

    buf = bytearray(b"ARPG" + struct.pack("<HH", 1, len(regions)))
    npts = 0
    for code in sorted(regions):
        buf += code.encode("ascii") + struct.pack("<H", len(regions[code]))
        for ring in regions[code]:
            buf += struct.pack("<I", len(ring))
            px = py = 0
            for x, y in ring:
                buf += encode_delta(x - px, y - py)
                px, py = x, y
            npts += len(ring)
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(buf)
    print(f"{len(regions)} regions, {npts} vertices, {len(buf)} bytes -> {out}")


if __name__ == "__main__":
    main()
