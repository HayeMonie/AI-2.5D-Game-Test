import collections
rows = [l.rstrip("\n").split("|") for l in open(r"D:\GodotProject\warducks\_door_gap.txt", encoding="utf-8-sig").read().splitlines()[1:]]
c = collections.Counter(r[5] for r in rows)
print("open_until 分布:", dict(sorted(c.items(), key=lambda kv: float(kv[0]))))
print("\n最宽缺口的 15 扇门：")
rows.sort(key=lambda r: -float(r[5]))
for r in rows[:15]:
    print("  open=%s  门=%s 宽=%s 位置=%s 落脚面=%s" % (r[5], r[0], r[2], r[1], r[4]))