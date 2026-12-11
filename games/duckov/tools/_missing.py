# -*- coding: utf-8 -*-
"""对照"关卡里看得见的实例"和"烘焙出来的碰撞体"，找出没有碰撞的那一批。

碰撞层 body 名是 B<序号>_<来源网格名>（tools/bake_level.gd:_safe_name），
Unity 源场景里的节点名就是来源网格名。两边配一遍，缺的就是漏存的实例。
"""
import io, os, re, sys, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

COL = r"D:\GodotProject\warducks\games\duckov\scenes\level34_collision.scn"
BODY = re.compile(rb"B\d+_[\x20-\x7e]{1,60}")
BAD = u'.:@"%[]=*/'


def safe_name(raw):
    s = raw
    for b in BAD:
        s = s.replace(b, "_")
    return s[:48]


def baked_names():
    data = open(COL, "rb").read()
    cnt = collections.Counter()
    for m in BODY.finditer(data):
        s = m.group(0).decode("ascii")
        cnt[s.split("_", 1)[1]] += 1
    return cnt


def unity_names():
    """ unity 场景里所有带网格的 MeshInstance3D 名字（含重复） """
    cnt = collections.Counter()
    for path in T.order:
        n = T.nodes[path]
        if not n["mesh"]:
            continue
        cnt[safe_name(n["name"])] += 1
    return cnt


if __name__ == "__main__":
    baked = baked_names()
    unity = unity_names()
    print("baked body names: %d kinds / %d bodies" % (len(baked), sum(baked.values())))
    print("unity instances : %d kinds / %d nodes" % (len(unity), sum(unity.values())))

    missing = collections.Counter()
    for name, need in unity.items():
        have = baked.get(name, 0)
        if have < need:
            missing[name] = need - have
    print("no-collision kinds: %d instances: %d" % (len(missing), sum(missing.values())))

    # 只看结构类名字，并把世界 AABB 打出来
    struct = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")
    ex = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
    door = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
    win = re.compile(r"(?i)window|windnow|glass|blinds|curtain")

    boxes = {}
    for x0, y0, z0, x1, y1, z1, name, base in A.all_boxes():
        boxes.setdefault(name, []).append((x0, y0, z0, x1, y1, z1))

    rows = []
    for name, n in missing.items():
        if ex.search(name):
            tag = "proxy"
        elif struct.search(name):
            tag = "STRUCT"
        else:
            continue
        for b in boxes.get(name, [])[:1]:
            sx, sy, sz = b[3] - b[0], b[4] - b[1], b[5] - b[2]
            rows.append((max(sx, sy, sz), tag, name, n, b))
    rows.sort(reverse=True)
    print("\n结构性缺失实例（按体积排序，前 40）：")
    for fp, tag, name, n, b in rows[:40]:
        print("  %-6s x%-2d %-34s size=%6.2f,%6.2f,%6.2f center=%.1f,%.1f,%.1f" % (
            tag, n, name[:34], b[3] - b[0], b[4] - b[1], b[5] - b[2],
            (b[0] + b[3]) / 2, (b[1] + b[4]) / 2, (b[2] + b[5]) / 2))

    px, pz, r = 260.8, -523.6, 45.0
    print("\n玩家附近缺失实例 %.0f m 内：" % r)
    near = []
    for name, n in missing.items():
        for b in boxes.get(name, []):
            cx, cz = (b[0] + b[3]) / 2, (b[2] + b[5]) / 2
            d = ((cx - px) ** 2 + (cz - pz) ** 2) ** 0.5
            if d > r:
                continue
            sx, sy, sz = b[3] - b[0], b[4] - b[1], b[5] - b[2]
            near.append((d, max(sx, sy, sz), name, n, b))
    near.sort(key=lambda t: -t[1])
    for d, fp, name, n, b in near[:40]:
        print("  d=%5.1f fp=%5.2f x%-2d %-32s size=%6.2f,%6.2f,%6.2f center=%.1f,%.1f,%.1f" % (
            d, fp, n, name[:32], b[3] - b[0], b[4] - b[1], b[5] - b[2],
            (b[0] + b[3]) / 2, (b[1] + b[4]) / 2, (b[2] + b[5]) / 2))
