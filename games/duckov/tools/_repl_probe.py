# -*- coding: utf-8 -*-
"""用 Python 复刻 bake_level.gd 的 _probe_wall，单步看某个门周围到底认出什么。

用法: python _repl_probe.py <门节点名>
"""
import io, os, sys, math, re
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A

AXIS_PROBE_R = 2.6
VFACE_MAX_TILT = 0.55
HOLE_BAND_LO = 0.15
HOLE_BAND_H = 0.75
HOLE_MIN_W = 0.55
HOLE_MAX_W = 6.0
HOLE_NEAR = 1.1
AXIS_THROUGH = 1.2
HOLE_JOIN = 0.02
DOOR_RE = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN_RE = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
EX_RE = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")


def load(base):
    vs, fs = [], []
    with io.open(os.path.join(A.MESH_DIR, base), "r", encoding="utf-8", errors="ignore") as fi:
        for line in fi:
            if line.startswith("v "):
                p = line.split()
                vs.append((float(p[1]), float(p[2]), float(p[3])))
            elif line.startswith("f "):
                p = line.split()[1:]
                idx = [int(t.split("/")[0]) - 1 for t in p]
                for i in range(1, len(idx) - 1):
                    fs.append((idx[0], idx[i], idx[i + 1]))
    return vs, fs


def xf_apply(xf, p):
    return (xf[0] * p[0] + xf[1] * p[1] + xf[2] * p[2] + xf[3],
            xf[4] * p[0] + xf[5] * p[1] + xf[6] * p[2] + xf[7],
            xf[8] * p[0] + xf[9] * p[1] + xf[10] * p[2] + xf[11])


target = sys.argv[1]
dxf = None
dbase = None
for path in T.order:
    n = T.nodes[path]
    if n["name"] == target and n["mesh"]:
        dxf = T.world_xf(path)
        dbase = os.path.basename(n["mesh"])
if dxf is None:
    print("找不到 " + target)
    sys.exit(1)

dvs, dfs = load(dbase)
wpts = [xf_apply(dxf, v) for v in dvs]
lo = [min(p[i] for p in wpts) for i in range(3)]
hi = [max(p[i] for p in wpts) for i in range(3)]
c = [(lo[i] + hi[i]) * 0.5 for i in range(3)]
print("%s AABB x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f]" % (
    target, lo[0], hi[0], lo[1], hi[1], lo[2], hi[2]))
y_lo = lo[1] - AXIS_PROBE_R
y_hi = min(c[1] + HOLE_BAND_H + HOLE_BAND_LO + 0.6, hi[1] + 0.3)
band_lo = lo[1] + HOLE_BAND_LO
band_hi = band_lo + HOLE_BAND_H
print("  y 窗口 %.2f..%.2f  判定带 %.2f..%.2f" % (y_lo, y_hi, band_lo, band_hi))

area_x = area_z = 0.0
iv_x, iv_z = [], []
for path in T.order:
    n = T.nodes[path]
    if not n["mesh"] or n["name"] == target:
        continue
    if DOOR_RE.search(n["name"]) or WIN_RE.search(n["name"]) or EX_RE.search(n["name"]):
        continue
    base = os.path.basename(n["mesh"])
    mm = A.mesh_minmax(base)
    if mm is None:
        continue
    xf = T.world_xf(path)
    lo2, hi2 = mm
    xs, ys, zs = [], [], []
    for ccx in (lo2[0], hi2[0]):
        for ccy in (lo2[1], hi2[1]):
            for ccz in (lo2[2], hi2[2]):
                q = xf_apply(xf, (ccx, ccy, ccz))
                xs.append(q[0]); ys.append(q[1]); zs.append(q[2])
    if min(xs) > c[0] + AXIS_PROBE_R or max(xs) < c[0] - AXIS_PROBE_R:
        continue
    if min(zs) > c[2] + AXIS_PROBE_R or max(zs) < c[2] - AXIS_PROBE_R:
        continue
    if min(ys) > y_hi or max(ys) < y_lo:
        continue
    vs, fs = load(base)
    nface = 0
    for tri in fs:
        p = [xf_apply(xf, vs[k]) for k in tri]
        a, b, d = p
        e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        e2 = (d[0] - a[0], d[1] - a[1], d[2] - a[2])
        cr = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2],
              e1[0] * e2[1] - e1[1] * e2[0])
        area = 0.5 * math.sqrt(cr[0] ** 2 + cr[1] ** 2 + cr[2] ** 2)
        if area <= 1e-5:
            continue
        if abs(cr[1]) > VFACE_MAX_TILT * 2.0 * area:
            continue
        lox, hix = min(q[0] for q in p), max(q[0] for q in p)
        loy, hiy = min(q[1] for q in p), max(q[1] for q in p)
        loz, hiz = min(q[2] for q in p), max(q[2] for q in p)
        if hiy < band_lo or loy > band_hi or hiy < y_lo or loy > y_hi:
            continue
        mx, mz = (lox + hix) * 0.5, (loz + hiz) * 0.5
        if abs(mx - c[0]) > AXIS_PROBE_R or abs(mz - c[2]) > AXIS_PROBE_R:
            continue
        nface += 1
        if abs(cr[2]) >= abs(cr[0]):
            area_z += area
            iv_z.append((lox, hix, mz))
        else:
            area_x += area
            iv_x.append((loz, hiz, mx))
    if nface:
        print("  参与统计: %-28s 竖面 %d 个" % (n["name"], nface))

print("  面积 X=%.2f Z=%.2f  区间数 X=%d Z=%d" % (area_x, area_z, len(iv_x), len(iv_z)))
axis_x = area_x >= area_z
through_c = c[0] if axis_x else c[2]
along_c = c[2] if axis_x else c[0]
src = iv_x if axis_x else iv_z
ivs = sorted([(e[0], e[1]) for e in src if abs(e[2] - through_c) <= AXIS_THROUGH])
print("  轴=%s 通过轴坐标 %.2f 面内轴坐标 %.2f  通过过滤后区间 %d" % (
    "X" if axis_x else "Z", through_c, along_c, len(ivs)))
merged = []
for a, b in ivs:
    if merged and a <= merged[-1][1] + HOLE_JOIN:
        merged[-1][1] = max(merged[-1][1], b)
    else:
        merged.append([a, b])
print("  合并后 %d 段:" % len(merged))
prev = None
for a, b in merged:
    gap = ""
    if prev is not None:
        w = a - prev
        d = 0.0
        if along_c < prev:
            d = prev - along_c
        elif along_c > a:
            d = along_c - a
        ok = HOLE_MIN_W <= w <= HOLE_MAX_W and d <= HOLE_NEAR
        gap = "   缺口 %.2f..%.2f 宽 %.2f 距门 %.2f  %s" % (
            prev, a, w, d, "接受" if ok else "拒")
    print("    [%.2f..%.2f]%s" % (a, b, gap))
    prev = b
