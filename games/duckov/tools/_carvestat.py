"""汇总 _carve.txt：渲染层被开凿的实例里，谁被削掉的面积最多。"""
import io

rows = []
for line in io.open("_carve.txt", encoding="utf-8", errors="replace"):
    p = line.strip().split("|")
    if len(p) < 6:
        continue
    rows.append((float(p[5]), p[0], p[1], p[2], float(p[3]), float(p[4]), p[6]))
rows.sort(reverse=True)
print("被开凿实例 %d 个；面积损失最大的 10 个：" % len(rows))
for r in rows[:10]:
    print(
        "  %5.1f%%  %-44s 三角 %s->%s  面积 %.1f->%.1f  盒子 %s 个"
        % (r[0], r[1], r[2], r[3], r[4], r[5], r[6])
    )
big = [r for r in rows if r[0] > 25.0]
print("损失超过 25%% 的 %d 个" % len(big))
