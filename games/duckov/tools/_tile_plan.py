"""Check a world tile layout straight from the tscn text.

Given one or more tiles (tscn + local clip rect + world offset) it reports how
many instances each tile keeps, the resulting world rect, and — the acceptance
criteria — whether the kept content of any two tiles overlaps and how wide the
seam gap between neighbours is.

Usage:
  python tools/_tile_plan.py plan.json

plan.json:
  [{"name":"desert","tscn":"D:/.../unity_level34.tscn",
    "clip":[-40,-950,800,260],"offset":[0,0]},   # x0,z0,x1,z1 ; offset x,z
   ...]
"""
import json
import sys

from _tile_scan import scan


def kept_ab(pts: list, clip, off):
    x0, z0, x1, z1 = clip
    ox, oz = off
    xs, ys, zs = [], [], []
    n = 0
    for x, y, z in pts:
        if x < x0 or x > x1 or z < z0 or z > z1:
            continue
        n += 1
        xs.append(x + ox)
        ys.append(y)
        zs.append(z + oz)
    if not n:
        return n, None
    return n, (min(xs), min(zs), max(xs), max(zs), min(ys), max(ys))


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    plan = json.load(open(sys.argv[1], encoding="utf-8"))
    total = 0
    kept_tot = 0
    boxes = []
    for t in plan:
        pts = scan(t["tscn"])
        n, ab = kept_ab(pts, t["clip"], t["offset"])
        total += len(pts)
        kept_tot += n
        boxes.append((t["name"], ab))
        print("%-8s 实例 %6d / %6d  保留 %5.1f%%  世界 x[%8.1f,%8.1f] z[%8.1f,%8.1f] y[%6.1f,%6.1f]"
              % (t["name"], n, len(pts), 100.0 * n / max(1, len(pts)),
                 ab[0], ab[2], ab[1], ab[3], ab[4], ab[5]))

    wx0 = min(b[1][0] for b in boxes)
    wz0 = min(b[1][1] for b in boxes)
    wx1 = max(b[1][2] for b in boxes)
    wz1 = max(b[1][3] for b in boxes)
    print("\n合计实例 %d / %d" % (kept_tot, total))
    print("世界 AABB x[%8.1f,%8.1f] z[%8.1f,%8.1f]  = %.0f x %.0f m  (%.2f km2)"
          % (wx0, wx1, wz0, wz1, wx1 - wx0, wz1 - wz0,
             (wx1 - wx0) * (wz1 - wz0) / 1e6))

    for i in range(len(boxes)):
        for j in range(i + 1, len(boxes)):
            a, b = boxes[i][1], boxes[j][1]
            ox = min(a[2], b[2]) - max(a[0], b[0])
            oz = min(a[3], b[3]) - max(a[1], b[1])
            if ox > 0 and oz > 0:
                print("!! 重叠 %s / %s : %.0f x %.0f m" % (boxes[i][0], boxes[j][0], ox, oz))
            elif ox <= 0 and oz <= 0:
                print("   相邻 %s / %s : 分离但两条轴都空 %.0f / %.0f m"
                      % (boxes[i][0], boxes[j][0], -ox, -oz))
            else:
                gap = -ox if ox <= 0 else -oz
                axis = "x" if ox <= 0 else "z"
                print("   缝隙 %s / %s : %.0f m (沿 %s)"
                      % (boxes[i][0], boxes[j][0], gap, axis))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
