"""从 _bake_doors.txt 里挑出落在指定世界盒子附近的门洞盒，打印它们的实际范围。"""
import io
import sys

X0, X1 = 260.0, 266.0
Z0, Z1 = -530.0, -520.0

rows = []
for line in io.open("_bake_doors.txt", encoding="utf-8", errors="replace"):
    p = line.strip().split("|")
    if len(p) < 9 or p[0] != "KEEP":
        continue
    pos = [float(v) for v in p[2].split(",")]
    size = [float(v) for v in p[3].split(",")]
    box = (
        pos[0], pos[0] + size[0],
        pos[1], pos[1] + size[1],
        pos[2], pos[2] + size[2],
    )
    if box[1] < X0 or box[0] > X1 or box[5] < Z0 or box[4] > Z1:
        continue
    rows.append((p[1], box, p[7], p[8]))

print("命中 %d 个门洞盒" % len(rows))
for name, b, axis, src in rows:
    print(
        "%-34s x[%8.2f..%8.2f] y[%6.2f..%6.2f] z[%9.2f..%9.2f] axis=%s src=%s"
        % (name, b[0], b[1], b[2], b[3], b[4], b[5], axis, src)
    )
