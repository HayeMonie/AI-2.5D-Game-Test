# -*- coding: utf-8 -*-
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T

with_mesh = [p for p in T.order if T.nodes[p]["mesh"]]
print("nodes:", len(T.order), "with mesh:", len(with_mesh))
missing = 0
for p in with_mesh[:2000]:
    base = os.path.basename(T.nodes[p]["mesh"])
    if not base.lower().endswith(".obj"):
        missing += 1
print("non-obj mesh refs in first 2000:", missing)
test = os.path.join(T.ROOT, "meshes", os.path.basename(T.nodes[with_mesh[0]]["mesh"]))
print("first mesh file exists:", os.path.exists(test), test)

import collections
near = 0
for p in with_mesh:
    xf = T.world_xf(p)
    o = (xf[3], xf[7], xf[11])
    d = ((o[0] - 261.9) ** 2 + (o[2] + 524.4) ** 2) ** 0.5
    if d < 15:
        near += 1
print("nodes within 15m (origin only):", near)
for p in with_mesh:
    xf = T.world_xf(p)
    o = (xf[3], xf[7], xf[11])
    d = ((o[0] - 261.9) ** 2 + (o[2] + 524.4) ** 2) ** 0.5
    if d < 12:
        print("   d=%5.2f %-40s %s" % (d, T.nodes[p]["name"], os.path.basename(T.nodes[p]["mesh"])))
