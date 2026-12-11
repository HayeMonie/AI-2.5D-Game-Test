"""量大地图面板的实际像素矩形：宽高比应该等于世界矩形 2220:1210 ≈ 1.834。
面板有橙色描边，先靠描边定位面板，再在面板里找"世界图"的绘制区
（地图纹理比面板底色亮，按亮度阈值切出来）。"""
import os
from PIL import Image

D = r"D:\GodotProject\warducks\games\duckov\tools"
NAME = "_world_07_bigmap_full"

im = Image.open(os.path.join(D, NAME + ".png")).convert("RGB")
w, h = im.size
px = im.load()


def is_orange(x, y):
    r, g, b = px[x, y]
    return r > 140 and 70 < g < 190 and b < 110 and r - b > 60


def lum(x, y):
    r, g, b = px[x, y]
    return 0.299 * r + 0.587 * g + 0.114 * b


# 橙色描边：取每一行/列里橙色像素最外的一圈
oxs, oys = [], []
for y in range(0, h):
    for x in range(0, w):
        if is_orange(x, y):
            oxs.append(x)
            oys.append(y)

if not oxs:
    print("没找到橙色描边")
    raise SystemExit(1)

x_min, x_max, y_min, y_max = min(oxs), max(oxs), min(oys), max(oys)
print("面板（橙色描边）bbox = x[%d,%d] y[%d,%d]  %dx%d"
      % (x_min, x_max, y_min, y_max, x_max - x_min, y_max - y_min))

# 面板内：世界图纹理明显比面板底色亮，按亮度找它的边界
thr = 62.0
cx0, cx1, cy0, cy1 = None, None, None, None
for x in range(x_min + 3, x_max - 2):
    hit = sum(1 for y in range(y_min + 3, y_max - 2, 4) if lum(x, y) > thr)
    if hit > (y_max - y_min) / 4 * 0.5:
        if cx0 is None:
            cx0 = x
        cx1 = x
for y in range(y_min + 3, y_max - 2):
    hit = sum(1 for x in range(x_min + 3, x_max - 2, 4) if lum(x, y) > thr)
    if hit > (x_max - x_min) / 4 * 0.5:
        if cy0 is None:
            cy0 = y
        cy1 = y

if None in (cx0, cx1, cy0, cy1):
    print("没切出世界图区域")
    raise SystemExit(1)

pw, ph = cx1 - cx0, cy1 - cy0
print("世界图绘制区 = x[%d,%d] y[%d,%d]  %dx%d  宽高比=%.3f" % (cx0, cx1, cy0, cy1, pw, ph, pw / ph))
print("世界矩形 2220x1210 宽高比 = %.3f   差 %.1f%%" % (2220 / 1210, abs(pw / ph - 2220 / 1210) / (2220 / 1210) * 100))

# 左右两半各自的内容占比：两块 tile 都得真的画出来
mid = (cx0 + cx1) // 2
for tag, xa, xb in [("左半 desert", cx0, mid), ("右半 farm", mid, cx1)]:
    tot = non = 0
    for y in range(cy0, cy1, 2):
        for x in range(xa, xb, 2):
            tot += 1
            if lum(x, y) > thr:
                non += 1
    print("  %s 有内容像素 %.1f%%" % (tag, 100 * non / tot))
