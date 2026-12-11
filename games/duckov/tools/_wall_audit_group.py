import re, os, collections
rep = r"D:\GodotProject\warducks\_wall_audit.txt"
rows = []
with open(rep, encoding="utf-8") as fh:
    next(fh)
    for line in fh:
        parts = line.rstrip("\n").split("|")
        if len(parts) < 5:
            continue
        rows.append(parts)
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")
buckets = collections.defaultdict(list)
for r in rows:
    mesh = os.path.basename(r[4])[:-4]
    name = mesh.split(" @")[0]
    buckets[name].append(r)
def area(r):
    sx, sy, sz = [float(v) for v in r[3].split(",")]
    return (sx, sy, sz)
print("总数=%d 不同网格=%d" % (len(rows), len(buckets)))
print()
print("== 结构类：看得见却没有碰撞 ==")
tot = 0
items = []
for name, rs in buckets.items():
    if not STRUCT.search(name):
        continue
    rs2 = [r for r in rs if not (EX.search(name) or DOOR.search(name) or WIN.search(name))]
    if not rs2:
        continue
    items.append((len(rs2), name, rs2))
items.sort(key=lambda t: -t[0])
for n, name, rs2 in items:
    tot += n
    print("%4d  %s" % (n, name))
print("结构类小计=%d" % tot)
print()
print("== 非结构类（按设计本来就没碰撞，列出来看看有没有漏网）==")
others = [(len(v), k) for k, v in buckets.items() if not STRUCT.search(k)]
others.sort(key=lambda t: -t[0])
for n, k in others[:25]:
    print("%4d  %s" % (n, k))