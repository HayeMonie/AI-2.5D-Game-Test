# -*- coding: utf-8 -*-
"""全局体检：每条射线在"看得见的网格"和"物理空间"两边各判一次。

   可见 + 物理挡      = 正常墙体
   可见 + 物理不挡    = 看得见却能穿过去（本次要修的病）
   不可见 + 物理挡    = 空气墙（同样要报，但不算这次的重点）
"""
import io, os, sys, math, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A
import _facade_cmp as F

RAYS = r"D:\GodotProject\warducks\_rays.txt"
ROUT = r"D:\GodotProject\warducks\_rays_out.txt"
OUT = r"D:\GodotProject\warducks\_ray_cmp.txt"


def hit_box(box, lo, hi):
    return not (box[3] < lo[0] or box[0] > hi[0]
                or box[4] < lo[1] or box[1] > hi[1]
                or box[5] < lo[2] or box[2] > hi[2])


def main():
    boxes = A.all_boxes()
    # 每个节点的路径 -> 名字，避免同名节点取错
    paths = [p for p in T.order if T.nodes[p]["mesh"]]
    inst = []
    for p in paths:
        b = None
        for x0, y0, z0, x1, y1, z1, name, base in boxes:
            if (name, base) == (T.nodes[p]["name"], os.path.basename(T.nodes[p]["mesh"])):
                b = (x0, y0, z0, x1, y1, z1)
                break
        if b is None:
            continue
        inst.append((T.nodes[p]["name"], os.path.basename(T.nodes[p]["mesh"]), T.world_xf(p), b))
    print("参与判定的实例 %d" % len(inst))

    loaded = {}
    cache = {}

    def tris_of(i):
        name, base, xf, box = inst[i]
        key = (name, base)
        if key in cache:
            return cache[key]
        if base not in loaded:
            loaded[base] = F.load(base)
        vs, fs = loaded[base]
        out = [[T.apply_xf(xf, vs[k]) for k in tri] for tri in fs]
        cache[key] = out
        return out

    phys = {}
    for line in io.open(ROUT, encoding="utf-8"):
        p = line.rstrip("\n").split("|")
        phys[p[0]] = p[1]

    rows = []
    for line in io.open(RAYS, encoding="utf-8"):
        p = line.rstrip("\n").split("|")
        tag = p[0]
        a = [float(v) for v in p[1].split(",")]
        b = [float(v) for v in p[2].split(",")]
        lo = [min(a[i], b[i]) for i in range(3)]
        hi = [max(a[i], b[i]) for i in range(3)]
        vis = []
        for i in range(len(inst)):
            if not hit_box(inst[i][3], lo, hi):
                continue
            n = sum(1 for w in tris_of(i) if F.tri_ray(a, b, w) is not None)
            if n:
                vis.append((inst[i][0], n))
        blocked = phys.get(tag, "-") != "-"
        rows.append((tag, bool(vis), blocked, vis))

    ghost = [r for r in rows if r[1] and not r[2]]
    air = [r for r in rows if not r[1] and r[2]]
    ok = [r for r in rows if r[1] and r[2]]
    free = [r for r in rows if not r[1] and not r[2]]
    print("射线 %d：正常 %d / 走得过去的实景墙 %d / 空气墙 %d / 本来就通 %d" % (
        len(rows), len(ok), len(ghost), len(air), len(free)))

    with io.open(OUT, "w", encoding="utf-8") as g:
        for tag, vis, blocked, det in rows:
            g.write("%s|%s|%s|%s\n" % (tag, "vis" if vis else "open",
                                       "blocked" if blocked else "free",
                                       " ".join("%s(%d)" % d for d in det[:4])))
    print("明细 -> %s" % OUT)

    # 按門聚总：一条ly heuristics则需要两条都 ghosts
    by = collections.defaultdict(list)
    for tag, vis, blocked, det in rows:
        name = tag.split("#")[0]
        by[name].append((vis, blocked, det))
    bad_doors = []
    for name, items in by.items():
        ghosts = sum(1 for v, b, d in items if v and not b)
        if ghosts:
            worst = max(items, key=lambda t: t[2][0][1] if t[2] else 0)
            bad_doors.append((ghosts, name, worst[2][:2]))
    bad_doors.sort(reverse=True)
    print("\n有\"看得见却走得过去\"问题的门：%d 扇" % len(bad_doors))
    for ghosts, name, det in bad_doors[:25]:
        print("  %-34s 可疑 %d/2 条  %s" % (name[:34], ghosts, det))


if __name__ == "__main__":
    main()
