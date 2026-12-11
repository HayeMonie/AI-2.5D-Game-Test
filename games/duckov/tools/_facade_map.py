# -*- coding: utf-8 -*-
"""把一面墙的世界立面扫成 ASCII 图：# = 粒子？

只对一个实例发力：沿立面的两个水平轴铺格子，每格沿法线打一条短射线，
看得见的网格在这个格子里有面就标 #，没有就标 .（= 那里本来就是洞口）。
"""
import io, os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _facade_cmp as F

INST = os.environ.get("FM_INST", "SM_Shop_01_Wall")
AXIS = os.environ.get("FM_AXIS", "Z")          # 立面法线轴：Z 表示墙沿 X 展开
Y0, Y1 = 0.05, 2.95
COL = 0.25
ROW = 0.2
DEPTH = 4.0          # 沿法线往墙里探的距离


def tris_of(name):
    """同名节点可能不止一个，全部收进来"""
    out = []
    for path in T.order:
        n = T.nodes[path]
        if n["name"] == name and n["mesh"]:
            base = os.path.basename(n["mesh"])
            vs, fs = F.load(base)
            xf = T.world_xf(path)
            out.append([[T.apply_xf(xf, vs[k]) for k in tri] for tri in fs])
    return [t for group in out for t in group]


def main():
    global Y1
    tris = tris_of(INST)
    print("%s 三角 %d" % (INST, len(tris)))
    xs = [p[0] for w in tris for p in w]
    ys = [p[1] for w in tris for p in w]
    zs = [p[2] for w in tris for p in w]
    X0, X1 = min(xs), max(xs)
    Z0, Z1 = min(zs), max(zs)
    print("实例世界包围盒 x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f]" % (
        X0, X1, min(ys), max(ys), Z0, Z1))
    Y1 = min(Y1, max(ys))
    rows = []
    y = Y1
    while y > Y0:
        if AXIS == "Z":
            line = ""
            x = X0
            while x <= X1:
                a = (x, y, Z1 + 2.0)
                b = (x, y, Z1 + 2.0 - DEPTH)
                hit = any(F.tri_ray(a, b, w) is not None for w in tris)
                line += "#" if hit else "."
                x += COL
        else:
            line = ""
            z = Z0
            while z <= Z1:
                a = (X0 - 2.0, y, z)
                b = (X0 - 2.0 + DEPTH, y, z)
                hit = any(F.tri_ray(a, b, w) is not None for w in tris)
                line += "#" if hit else "."
                z += COL
        rows.append((y, line))
        y -= ROW
    if AXIS == "Z":
        head = "x=%.1f" % X0
        print("        " + "".join("%d" % (int(X0 + i * COL) % 10) for i in range(len(rows[0][1]))))
    for y, line in rows:
        print("y=%4.1f  %s" % (y, line))


if __name__ == "__main__":
    main()
