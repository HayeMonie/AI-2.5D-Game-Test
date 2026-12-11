# -*- coding: utf-8 -*-
"""同一条(水平)射线上对比"看得见的网格"和"物理是不是挡住"。

射线表 _rays.txt / 物理结果 _rays_out.txt，这里用 OBJ 三角在 CPU 上再判一次可见遮挡。
两边结果不一致的行就是"看得见、tring撮不到"的位置。
"""
import io, os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

Y = 1.05


def load(base):
    vs, fs = [], []
    with io.open(os.path.join(A.MESH_DIR, base), "r", encoding="utf-8", errors="ignore") as fi:
        for line in fi:
            if line.startswith("v "):
                p = line.split()
                try:
                    vs.append((float(p[1]), float(p[2]), float(p[3])))
                except ValueError:
                    pass
            elif line.startswith("f "):
                p = line.split()[1:]
                try:
                    idx = [int(t.split("/")[0]) - 1 for t in p]
                except ValueError:
                    continue
                for i in range(1, len(idx) - 1):
                    fs.append((idx[0], idx[i], idx[i + 1]))
    return vs, fs


def tri_ray(src, dst, w):
    """Moeller-Trumbore，返回是否相交"""
    o, d = src, (dst[0] - src[0], dst[1] - src[1], dst[2] - src[2])
    v0, v1, v2 = w
    e1 = (v1[0] - v0[0], v1[1] - v0[1], v1[2] - v0[2])
    e2 = (v2[0] - v0[0], v2[1] - v0[1], v2[2] - v0[2])
    h = (d[1] * e2[2] - d[2] * e2[1], d[2] * e2[0] - d[0] * e2[2], d[0] * e2[1] - d[1] * e2[0])
    a = e1[0] * h[0] + e1[1] * h[1] + e1[2] * h[2]
    if abs(a) < 1e-9:
        return None
    f = 1.0 / a
    s = (o[0] - v0[0], o[1] - v0[1], o[2] - v0[2])
    u = f * (s[0] * h[0] + s[1] * h[1] + s[2] * h[2])
    if u < 0.0 or u > 1.0:
        return None
    q = (s[1] * e1[2] - s[2] * e1[1], s[2] * e1[0] - s[0] * e1[2], s[0] * e1[1] - s[1] * e1[0])
    v = f * (d[0] * q[0] + d[1] * q[1] + d[2] * q[2])
    if v < 0.0 or u + v > 1.0:
        return None
    t = f * (e2[0] * q[0] + e2[1] * q[1] + e2[2] * q[2])
    if not (1e-6 < t < 1.0):
        return None
    return t


def visible_tris(a, b, geo):
    """返回挡在这条射线上的最小 t 值"""
    out = []
    best = 2.0
    winner = None
    ray_len = math.sqrt(sum((b[i] - a[i]) ** 2 for i in range(3)))
    for name, xf, tris, _box in geo:
        n = 0
        tmin = 2.0
        for tri in tris:
            w = [T.apply_xf(xf, tri[k]) for k in range(3)]
            t = tri_ray(a, b, w)
            if t is not None:
                n += 1
                if t < tmin:
                    tmin = t
        if n:
            out.append((name, n, tmin * ray_len))
    out.sort(key=lambda r: r[2])
    return out


def main():
    boxes = A.all_boxes()
    # 先把射线附近的实例按盒子捞出来，再逐个解几何（否则要解全图三角，太慢）
    near = []
    for x0, y0, z0, x1, y1, z1, name, base in boxes:
        if not (253.0 <= x1 and x0 <= 272.0 and -538.0 <= z1 and z0 <= -520.0):
            continue
        if y1 < 0.5:
            continue
        near.append((x0, y0, z0, x1, y1, z1, name, base))
    print("射线附近的实例 %d" % len(near))

    loaded = {}
    geo = []
    for x0, y0, z0, x1, y1, z1, name, base in near:
        if len(name) == 0:
            continue
        path = None
        for pth in T.order:
            n = T.nodes[pth]
            if n["name"] == name and n["mesh"] and os.path.basename(n["mesh"]) == base:
                path = pth
                break
        if path is None:
            continue
        if base not in loaded:
            loaded[base] = load(base)
        vs, fs = loaded[base]
        if not fs:
            continue
        xf = T.world_xf(path)
        tris = [tuple(vs[k] for k in tri) for tri in fs]
        geo.append((name, xf, tris, (x0, y0, z0, x1, y1, z1)))

    print("参与判定的实例 %d" % len(geo))
    res = {}
    for line in io.open(r"D:\GodotProject\warducks\_rays_out.txt", encoding="utf-8"):
        p = line.rstrip("\n").split("|")
        res[p[0]] = p[1]

    def hit_box(box, a, b):
        lo = [min(a[i], b[i]) for i in range(3)]
        hi = [max(a[i], b[i]) for i in range(3)]
        return not (box[3] < lo[0] or box[0] > hi[0]
                    or box[4] < lo[1] or box[1] > hi[1]
                    or box[5] < lo[2] or box[2] > hi[2])

    bad = []
    detail = []
    for line in io.open(r"D:\GodotProject\warducks\_rays.txt", encoding="utf-8"):
        p = line.rstrip("\n").split("|")
        tag, sa, sb = p[0], p[1].split(","), p[2].split(",")
        a = (float(sa[0]), float(sa[1]), float(sa[2]))
        b = (float(sb[0]), float(sb[1]), float(sb[2]))
        cand = [g for g in geo if hit_box(g[3], a, b)]
        vis = visible_tris(a, b, cand)
        blocked = res.get(tag, "-") != "-"
        if vis and not blocked:
            bad.append((tag, vis))
        detail.append((tag, blocked, vis[:2]))
    print("\n看得见却没有碰撞体挡住的射线：%d 条" % len(bad))
    for tag, vis in bad:
        top = vis[:3]
        print("  %-10s 最近可见面 %s" % (tag,
              " | ".join("%s x%d @%.2f m" % (n, c, d) for n, c, d in top)))
    print("\n（对照）被挡住的几条：")
    for tag, blocked, vis in detail[:6]:
        print("  %-10s blocked=%s %s" % (tag, blocked, vis))


if __name__ == "__main__":
    main()
