# -*- coding: utf-8 -*-
import io, os, re, math

PX, PZ = 260.8, -523.6
R = 30.0

EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")

rows = []
with io.open(r"D:\GodotProject\warducks\_hole_audit.txt", encoding="utf-8") as f:
    hdr = f.readline().strip().split("|")
    for line in f:
        p = line.rstrip("\n").split("|")
        if len(p) < 13:
            continue
        x, y, z = [float(v) for v in p[2].split(",")]
        if math.hypot(x - PX, z - PZ) <= R:
            rows.append(p)

print("hdr:", hdr)
print("rows near: %d" % len(rows))


def base_of(p):
    return os.path.basename(p[4])[:-4].split(" @")[0]


def cls(nm):
    if EX.search(nm):
        return "excluded"
    if DOOR.search(nm):
        return "door"
    if WIN.search(nm):
        return "window"
    if STRUCT.search(nm):
        return "struct"
    return "prop"


rows.sort(key=lambda p: -float(p[8]))
print("%-34s %-8s %6s %6s %5s %7s %7s %-30s %8s %s" % (
    "mesh", "class", "area", "area_u", "%u", "hole_w", "hole_h", "inst_pos", "door_d", "door"))
for p in rows[:40]:
    nm = base_of(p)
    hs = [float(v) for v in p[10].split(",")]
    w, h = max(hs[0], hs[2]), hs[1]
    print("%-34s %-8s %6.1f %6.1f %4.0f%% %7.2f %7.2f %-30s %8.2f %s" % (
        nm[:34], cls(nm), float(p[7]), float(p[8]),
        100.0 * int(p[6]) / max(int(p[5]), 1), w, h, p[2][:30], float(p[12]), p[11]))
