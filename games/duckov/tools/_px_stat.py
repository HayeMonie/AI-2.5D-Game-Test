"""截图像素统计：看 3D 区域里有没有大片纯黑（空洞）或纯白（天空/未加载）。"""
import os
from collections import Counter
from PIL import Image

D = r"D:\GodotProject\warducks\games\duckov\tools"


def stat(name):
    im = Image.open(os.path.join(D, name + ".png")).convert("RGB")
    w, h = im.size
    px = im.load()
    c = Counter()
    black = white = tot = 0
    for y in range(130, h - 210, 3):
        for x in range(0, w, 3):
            if x < 220 and y < 300:   # 左上角小地图
                continue
            r, g, b = px[x, y]
            tot += 1
            c[(r // 32, g // 32, b // 32)] += 1
            if r < 18 and g < 18 and b < 18:
                black += 1
            if r > 240 and g > 240 and b > 240:
                white += 1
    print("%-24s tot=%d black=%.2f%% white=%.2f%%" % (name, tot, 100 * black / tot, 100 * white / tot))
    for k, v in c.most_common(4):
        print("    bucket%s %5.1f%%" % (k, 100 * v / tot))


for n in ["_world_00_spawn_default", "_world_01_desert_spawn", "_world_02_seam_west",
          "_world_03_seam_east", "_world_04_farm_west", "_world_05_farm_spawn",
          "_world_06_bigmap"]:
    p = os.path.join(D, n + ".png")
    if os.path.exists(p):
        stat(n)
