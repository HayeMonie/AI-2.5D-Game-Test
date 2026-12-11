import re, os, math, collections
rep = r"D:\GodotProject\warducks\_wall_audit.txt"
doors = r"D:\GodotProject\warducks\_bake_doors.txt"
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")

prisms = []
with open(doors, encoding="utf-8") as fh:
    for line in fh:
        p = line.rstrip("\n").split("|")
        if len(p) < 8 or p[0] != "KEEP":
            continue
        pos = [float(v) for v in p[2].split(",")]
        size = [float(v) for v in p[3].split(",")]
        centre = (pos[0] + size[0] / 2, pos[2] + size[2] / 2)
        prisms.append({"name": p[1], "pos": pos, "size": size, "c": centre})
print("开门洞 prism=%d" % len(prisms))

rows = []
with open(rep, encoding="utf-8") as fh:
    next(fh)
    for line in fh:
        parts = line.rstrip("\n").split("|")
        if len(parts) < 5:
            continue
        rows.append(parts)

cand = []
for r in rows:
    mesh = os.path.basename(r[4])[:-4]
    name = mesh.split(" @")[0]
    if not STRUCT.search(name):
        continue
    if EX.search(name) or DOOR.search(name) or WIN.search(name):
        continue
    pos = [float(v) for v in r[2].split(",")]
    size = [float(v) for v in r[3].split(",")]
    best = None
    for pr in prisms:
        d = math.hypot(pos[0] - pr["c"][0], pos[2] - pr["c"][1])
        if best is None or d < best[0]:
            best = (d, pr)
    cand.append((best[0], name, pos, size, best[1], r[0], r[1]))

cand.sort(key=lambda t: t[0])
print("\n== 结构类缺碰撞实例，按到最近门洞的距离排序 ==")
for d, name, pos, size, pr, g, idx in cand:
    print("距门%.2fm  %s  group=%s idx=%s pos=(%.1f,%.1f,%.1f) size=(%.1f,%.1f,%.1f) 门=%s 门盒=(%.1f,%.1f,%.1f)" % (
        d, name, g, idx, pos[0], pos[1], pos[2], size[0], size[1], size[2], pr["name"], pr["size"][0], pr["size"][1], pr["size"][2]))