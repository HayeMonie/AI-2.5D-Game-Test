# -*- coding: utf-8 -*-
"""挑出玩家附近、-hole_audit 判定为"表面没有实体"的结构体实例，
写成 res://_frame_cands.txt 给 Godot 去问"这些点有没有出现在画面里"。
"""
import io, os, re, math

PX, PZ, R = 260.8, -523.6, 45.0

EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")

out = []
with io.open(r"D:\GodotProject\warducks\_hole_audit.txt", encoding="utf-8") as f:
    f.readline()
    for line in f:
        p = line.rstrip("\n").split("|")
        if len(p) < 13:
            continue
        nm = os.path.basename(p[4])[:-4].split(" @")[0]
        if EX.search(nm) or DOOR.search(nm) or WIN.search(nm) or not STRUCT.search(nm):
            continue
        un, tot = int(p[6]), max(int(p[5]), 1)
        if un / tot < 0.3:
            continue
        hp = [float(v) for v in p[9].split(",")]
        if math.hypot(hp[0] - PX, hp[2] - PZ) > R:
            continue
        hs = [float(v) for v in p[10].split(",")]
        ip = [float(v) for v in p[2].split(",")]
        out.append((nm, hp, hs, ip, un, tot, float(p[12])))

path = r"D:\GodotProject\warducks\_frame_cands.txt"
with io.open(path, "w", encoding="utf-8") as g:
    g.write("instance=%.2f,%.2f,%.2f\n" % (PX, 0.4, PZ))
    for nm, hp, hs, ip, un, tot, dd in out:
        g.write("%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%d/%d|%.1f\n" % (
            nm, hp[0], hp[1], hp[2], hs[0], hs[1], hs[2],
            ip[0], ip[1], ip[2], un, tot, dd))
print("候选 %d -> %s" % (len(out), path))
for nm, hp, hs, ip, un, tot, dd in out:
    print("   %-28s 洞心 %7.1f,%6.1f,%8.1f  尺寸 %.1f,%.1f,%.1f  %d/%d" % (
        nm[:28], hp[0], hp[1], hp[2], hs[0], hs[1], hs[2], un, tot))
