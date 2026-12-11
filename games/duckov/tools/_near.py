# -*- coding: utf-8 -*-
import io, os, math

PX, PZ = 260.8, -523.6


def load(path):
    rows = []
    with io.open(path, encoding="utf-8") as f:
        head = f.readline()
        for line in f:
            p = line.rstrip("\n").split("|")
            if len(p) < 5:
                continue
            rows.append(p)
    return head.strip(), rows


head, rows = load(r"D:\GodotProject\warducks\_wall_audit.txt")
print("== %s (%d) ==" % (head, len(rows)))
near = []
for r in rows:
    x, y, z = [float(v) for v in r[2].split(",")]
    d = math.hypot(x - PX, z - PZ)
    if d < 45.0:
        near.append((d, r))
near.sort(key=lambda t: t[0])
for d, r in near:
    print("  d=%5.1f %s #%s pos=%s size=%s mesh=%s" % (
        d, r[0], r[1], r[2], r[3], os.path.basename(r[4])))

print()
head2, drows = load(r"D:\GodotProject\warducks\_door_gap.txt")
print("== doors near ==")
dn = []
for r in drows:
    x, y, z = [float(v) for v in r[1].split(",")]
    d = math.hypot(x - PX, z - PZ)
    if d < 60.0:
        dn.append((d, r))
dn.sort(key=lambda t: t[0])
for d, r in dn:
    print("  d=%5.1f %s pos=%s %s" % (d, r[0], r[1], "|".join(r[2:])))
