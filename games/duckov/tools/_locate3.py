# -*- coding: utf-8 -*-
"""FFT 版小地图定位：扫一遍 UI 缩放假设，取相关性最高的一组。

小地图逻辑尺寸 176 px / 边距 18 px，覆盖 58 m；烘焙贴图 2.5 px/m，
所以它在贴图里对应 145x145 的一块，中心就是玩家。
截图可能整体缩放过（K 未知），所以按 K 扫一遍。
"""
import numpy as np
from PIL import Image

SRC = r"C:\Users\adrianxia\.magiclomix\runtime\images\s-bXAGRR\image-prepared\6dfab8a583752fb48d6a232bb20995cbba4b72f812fb08c417b7fedbd4c9a10d.webp"
MAP = r"D:\GodotProject\warducks\games\duckov\art\level\map_level34.png"
MAP_X0, MAP_Z0, MAP_W, MAP_H = 60.0, -720.0, 680.0, 900.0
MAP_PZ, MAP_PX = 2250, 1700
TILE = 145          # 58 m * 2.5 px/m

shot = Image.open(SRC).convert("L")
W, H = shot.size
sa = np.asarray(shot, dtype=np.float32)
big = np.asarray(Image.open(MAP).convert("L"), dtype=np.float32)

# 积分图，算窗口均值/方差
def integral(a):
    c = np.zeros((a.shape[0] + 1, a.shape[1] + 1), dtype=np.float64)
    c[1:, 1:] = np.cumsum(np.cumsum(a, 0), 1)
    return c


I1 = integral(big)
I2 = integral(big * big)
BIGF = np.fft.rfft2(big)

bests = []
for k in np.arange(0.60, 2.05, 0.02):
    s = int(round(176.0 * k))
    m = int(round(18.0 * k))
    x0, y0 = W - m - s, m
    if x0 < 0 or y0 < 0 or y0 + s > H:
        continue
    crop = sa[y0:y0 + s, x0:x0 + s]
    tpl = np.asarray(Image.fromarray(crop.astype(np.uint8)).resize((TILE, TILE)), dtype=np.float32)
    tpl = tpl - tpl.mean()
    tn = float(np.sqrt((tpl * tpl).sum()))
    if tn <= 0:
        continue
    n = float(TILE * TILE)
    pad = np.zeros_like(big)
    pad[:TILE, :TILE] = np.flipud(np.fliplr(tpl))
    cross = np.fft.irfft2(np.fft.rfft2(pad) * BIGF, big.shape)
    cross = cross[TILE - 1:, TILE - 1:]
    # 窗口均值
    mean = (I1[TILE:, TILE:] - I1[:big.shape[0] - TILE + 1, TILE:] -
            I1[TILE:, :big.shape[1] - TILE + 1] +
            I1[:big.shape[0] - TILE + 1, :big.shape[1] - TILE + 1]) / n
    sqmean = (I2[TILE:, TILE:] - I2[:big.shape[0] - TILE + 1, TILE:] -
              I2[TILE:, :big.shape[1] - TILE + 1] +
              I2[:big.shape[0] - TILE + 1, :big.shape[1] - TILE + 1]) / n
    var = np.maximum(sqmean - mean * mean, 0.0)
    den = np.sqrt(var * n) * tn
    ok = den > 1e-6
    score = np.full(den.shape, -2.0)
    score[ok] = cross[ok] / den[ok]
    idx = np.unravel_index(np.argmax(score), score.shape)
    bests.append((float(score[idx]), k, idx[0], idx[1], s, m))

bests.sort(reverse=True)
print("top hypotheses:")
for score, k, r0, c0, s, m in bests[:8]:
    cz = r0 + TILE // 2
    cx = c0 + TILE // 2
    wx = MAP_X0 + cx / MAP_PX * MAP_W
    wz = MAP_Z0 + cz / MAP_PZ * MAP_H
    print("  score=%.3f ui_k=%.2f box=%d margin=%d -> center=(%.1f, %.1f)" % (
        score, k, s, m, wx, wz))
