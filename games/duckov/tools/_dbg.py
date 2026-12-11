import collections
rows = [l.rstrip("\n").split("|") for l in open(r"D:\GodotProject\warducks\_carve.txt", encoding="utf-8-sig").read().splitlines() if l.strip()]
buckets = collections.Counter()
for r in rows:
    lost = float(r[5])
    b = int(lost // 10) * 10
    buckets[b] += 1
print("实例=%d" % len(rows))
for k in sorted(buckets):
    print("  损失 %d-%d%%: %d 个" % (k, k+10, buckets[k]))
worst = sorted(rows, key=lambda r: -float(r[5]))
print("\n损失最多的 12 个：")
for r in worst[:12]:
    print("  %-32s 损失=%.1f%% 面积 %.1f -> %.1f  prism=%s" % (r[0], float(r[5]), float(r[3]), float(r[4]), r[6]))