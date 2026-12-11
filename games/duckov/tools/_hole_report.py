import os, re, collections
rep = r"D:\GodotProject\warducks\_hole_audit.txt"
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")

rows = []
with open(rep, encoding="utf-8") as fh:
    hdr = next(fh)
    for line in fh:
        p = line.rstrip("\n").split("|")
        if len(p) < 13:
            continue
        rows.append(p)

def base(p):
    return os.path.basename(p[4])[:-4].split(" @")[0]

struct = []
for p in rows:
    nm = base(p)
    if not STRUCT.search(nm) or EX.search(nm) or DOOR.search(nm) or WIN.search(nm):
        continue
    struct.append(p)

def hole_dims(p):
    hs = [float(v) for v in p[10].split(",")]
    # 洞的宽高：水平两维取大者，竖直一维
    return max(hs[0], hs[2]), hs[1]

struct.sort(key=lambda p: -float(p[8]))
print("总行数=%d 结构类有洞=%d" % (len(rows), len(struct)))
print()
print("==" * 3, "结构类：缺碰撞面积最大的 30 条", "==" * 3)
print("%-28s %7s %7s %6s %6s %-34s %8s %7s" % ("mesh","area_un","hole_w","hole_h","%un","pos","door_dist","door"))
for p in struct[:30]:
    w, h = hole_dims(p)
    print("%-28s %7.1f %7.2f %6.2f %6.0f%% %-34s %8.2f %s" % (
        base(p)[:28], float(p[8]), w, h, 100.0*int(p[6])/max(int(p[5]),1), p[2][:34], float(p[12]), p[11]))