"""同一机位、同一块地，雾漂 30 秒前后两张图的差分。

判据：锈色（红明显高于蓝）像素占比的落差。雾挪走了就该从"满屏锈色"掉到接近 0。
"""
import numpy as np
from PIL import Image

t0 = np.asarray(Image.open("_rust_fog_ground_t0.png").convert("RGB")).astype(int)
t30 = np.asarray(Image.open("_rust_fog_ground_t30.png").convert("RGB")).astype(int)


def rust_frac(img):
    r, g, b = img[..., 0], img[..., 1], img[..., 2]
    m = (r - b > 45) & (r - g > 20)
    return 100.0 * m.sum() / m.size


f0, f30 = rust_frac(t0), rust_frac(t30)
diff = (np.abs(t0 - t30).sum(axis=2) > 30)
print("锈色像素占比  t0=%.1f%%  t30=%.1f%%" % (f0, f30))
print("两张图不同的像素 = %.1f%%" % (100.0 * diff.sum() / diff.size))
px0, px30 = t0[diff], t30[diff]
print("差异处平均色  t0 RGB=(%.0f, %.0f, %.0f) → t30 RGB=(%.0f, %.0f, %.0f)" % (
    *px0.mean(axis=0), *px30.mean(axis=0)))

# 并排对照图
w = t0.shape[1]
side = Image.new("RGB", (w * 2 + 12, t0.shape[0]), (255, 255, 255))
side.paste(Image.open("_rust_fog_ground_t0.png").convert("RGB"), (0, 0))
side.paste(Image.open("_rust_fog_ground_t30.png").convert("RGB"), (w + 12, 0))
side.save("_rust_fog_ground_ab.png")
print("已存 _rust_fog_ground_ab.png（左 t=0 / 右 t=30s）")
