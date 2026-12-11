# -*- coding: utf-8 -*-
"""统计某个 OBJ 的顶点 / 面数量、局部 AABB，跟 Godot 那边解出来的对一下。

用法: python _vcount.py "<网格文件名>"
"""
import io, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _around as A

NAME = sys.argv[1]
path = os.path.join(A.MESH_DIR, NAME)
vs = []
fs = []
quads = 0
with io.open(path, "r", encoding="utf-8", errors="ignore") as fi:
    for line in fi:
        if line.startswith("v "):
            p = line.split()
            vs.append((float(p[1]), float(p[2]), float(p[3])))
        elif line.startswith("f "):
            p = line.split()[1:]
            if len(p) == 4:
                quads += 1
            idx = [int(t.split("/")[0]) - 1 for t in p]
            for i in range(1, len(idx) - 1):
                fs.append((idx[0], idx[i], idx[i + 1]))
lo = [min(v[i] for v in vs) for i in range(3)]
hi = [max(v[i] for v in vs) for i in range(3)]
print("%s: 顶点 %d，面 %d（其中四边形 %d），三角化后 %d" % (NAME, len(vs), fs and len(fs) or 0, quads, len(fs)))
print("  局部 AABB x[%.3f..%.3f] y[%.3f..%.3f] z[%.3f..%.3f]" % (
    lo[0], hi[0], lo[1], hi[1], lo[2], hi[2]))
print("  前 5 个顶点: %s" % ["(%.3f,%.3f,%.3f)" % v for v in vs[:5]])
print("  前 3 个三角: %s" % ["%s" % (t,) for t in fs[:3]])
