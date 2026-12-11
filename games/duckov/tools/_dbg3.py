# -*- coding: utf-8 -*-
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

targets = ["SM_Restraunt_02_Door_1_1 @1281.obj", "SM_Restraunt_02_Door_1_2 @1838.obj"]
for t in targets:
    p = os.path.join(A.MESH_DIR, t)
    print(t, os.path.exists(p))
    print("   minmax:", A.mesh_minmax(t))

for name in ["SM_Restraunt_02_Door_1_2_6", "SM_Restraunt_02_Door_1_2_26"]:
    for path in T.order:
        if T.nodes[path]["name"] == name:
            base = os.path.basename(T.nodes[path]["mesh"])
            xf = T.world_xf(path)
            mm = A.mesh_minmax(base)
            lo, hi = mm
            pts = [T.apply_xf(xf, c) for c in ((lo[0], lo[1], lo[2]), (hi[0], hi[1], hi[2]))]
            print(name, "xform=", xf)
            print("    local", lo, hi)
            print("    world", pts)
