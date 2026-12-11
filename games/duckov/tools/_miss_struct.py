# -*- coding: utf-8 -*-
"""全图扫描：名字像结构体、却没烘进碰撞层的实例（排除门/窗/隐形代理）。"""
import sys, os, re, io
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _missing as M
import _around as A

STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")

baked = M.baked_names()
unity = M.unity_names()
missing = M.collections.Counter()
for name, need in unity.items():
    have = baked.get(name, 0)
    if have < need:
        missing[name] = need - have

boxes = {}
for x0, y0, z0, x1, y1, z1, name, base in A.all_boxes():
    boxes.setdefault(name, []).append((x0, y0, z0, x1, y1, z1))

rows = []
for nm, n in missing.items():
    if EX.search(nm) or DOOR.search(nm) or WIN.search(nm):
        continue
    if not STRUCT.search(nm):
        continue
    for b in boxes.get(nm, [])[:1]:
        rows.append((max(b[3] - b[0], b[4] - b[1], b[5] - b[2]), nm, n, b))
rows.sort(reverse=True)

print("名字像结构体却没有碰撞体的实例：%d" % len(rows))
for fp, nm, n, b in rows[:50]:
    print("  %-38s size=%6.2f,%6.2f,%6.2f center=%.1f,%.1f,%.1f" % (
        nm[:38], b[3] - b[0], b[4] - b[1], b[5] - b[2],
        (b[0] + b[3]) / 2, (b[1] + b[4]) / 2, (b[2] + b[5]) / 2))
