# -*- coding: utf-8 -*-
"""全关卡排一遍"结构类 × 人钻得过去的大洞 × 洞口附近没有门"。

_hole_audit.txt 是每实例抽 24 个三角、沿法线两侧 0.45 m 探有没有实体，
这里再按"洞够不够人过 / 旁边有没有合法门"过滤，剩下的就是真 bug。
"""
import io, os, re, math

PX, PZ = 260.8, -523.6

EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")

rows = []
with io.open(r"D:\GodotProject\warducks\_hole_audit.txt", encoding="utf-8") as f:
    f.readline()
    for line in f:
        p = line.rstrip("\n").split("|")
        if len(p) < 13:
            continue
        rows.append(p)
print("审核行 %d" % len(rows))


def base_of(p):
    return os.path.basename(p[4])[:-4].split(" @")[0]


def frac(p):
    return int(p[6]), int(p[5])


cand = []
for p in rows:
    nm = base_of(p)
    if EX.search(nm) or DOOR.search(nm) or WIN.search(nm):
        continue
    if not STRUCT.search(nm):
        continue
    un, tot = frac(p)
    hs = [float(v) for v in p[10].split(",")]
    w, h = max(hs[0], hs[2]), hs[1]
    if w < 1.0 or h < 1.5:
        continue
    if float(p[12]) < 3.0:      # 3 m 内有门 -> 大概率是合法门洞
        continue
    pos = [float(v) for v in p[2].split(",")]
    cand.append((w * h, 1.0 * un / max(tot, 1), w, h, nm, pos, float(p[12])))

cand.sort(reverse=True)
print("候选 %d\n" % len(cand))
print("%-30s %7s %6s %6s %6s  %-28s %s" % ("mesh", "面积", "丢失%", "洞宽", "洞高", "实例位置", "离玩家"))
for area, fr, w, h, nm, pos, dd in cand[:25]:
    d = math.hypot(pos[0] - PX, pos[2] - PZ)
    print("%-30s %7.1f %5.0f%% %6.2f %6.2f  %-28s %6.1f m (门 %.1f)" % (
        nm[:30], area, fr * 100, w, h, "%.1f,%.1f,%.1f" % (pos[0], pos[1], pos[2]), d, dd))

print("\n== 靠近玩家 30 m 内的候选 ==")
for area, fr, w, h, nm, pos, dd in cand:
    d = math.hypot(pos[0] - PX, pos[2] - PZ)
    if d <= 30.0:
        print("  d=%5.1f %-30s 洞 %.2f x %.2f 丢失 %.0f%% 实例 %s 门 %.1f" % (
            d, nm[:30], w, h, fr * 100, "%.1f,%.1f,%.1f" % (pos[0], pos[1], pos[2]), dd))
