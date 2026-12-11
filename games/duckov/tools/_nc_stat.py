# -*- coding: utf-8 -*-
import io, collections

ROWS = []
for line in io.open(r"D:\GodotProject\warducks\_nocollision.txt", encoding="utf-8"):
    p = line.rstrip("\n").split("|")
    if len(p) >= 4:
        ROWS.append(p)
print("total", len(ROWS))
print(collections.Counter(r[0] for r in ROWS).most_common(30))


def fp(r):
    return max(float(x) for x in r[3].split(","))


for want in ("", "prop", "carved_away", "tiny", "nofaces", "invisible_proxy"):
    sel = sorted([r for r in ROWS if r[0] == want], key=fp, reverse=True)
    if not sel:
        continue
    print("== reason=%r n=%d ==" % (want, len(sel)))
    for r in sel[:15]:
        print("   %-46s c=%s size=%s" % (r[1][:46], r[2], r[3]))
