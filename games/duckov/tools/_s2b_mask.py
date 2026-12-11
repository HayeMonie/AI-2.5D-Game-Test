"""把两张图的锈色像素单独抠出来数，并裁一块近景放大，肉眼核对。"""
import numpy as np
from PIL import Image

before = np.asarray(Image.open("_rust_wire_before.png").convert("RGB")).astype(int)
after = np.asarray(Image.open("_rust_wire.png").convert("RGB")).astype(int)
h, w, _ = before.shape
ground = slice(int(h * 0.50), h)


def mask(img):
    r, g, b = img[..., 0], img[..., 1], img[..., 2]
    # 锈色：红明显高于蓝、也高于绿（导线草 u_tip .72/.40/.13）
    return (r - b > 40) & (r - g > 15)


mb, ma = mask(before)[ground], mask(after)[ground]
print("锈色像素 before=%d after=%d 增加=%d" % (mb.sum(), ma.sum(), ma.sum() - mb.sum()))

ys, xs = np.nonzero(ma)
if len(ys):
    print("after 锈色分布 y %d..%d x %d..%d  中位 y=%d" % (ys.min(), ys.max(), xs.min(), xs.max(), int(np.median(ys))))
ys2, xs2 = np.nonzero(mb)
if len(ys2):
    print("before 锈色分布 y %d..%d x %d..%d  中位 y=%d" % (ys2.min(), ys2.max(), xs2.min(), xs2.max(), int(np.median(ys2))))

# 近景裁一块（画面下方中间），两张并排放大 2 倍
box = (int(w * 0.30), int(h * 0.62), int(w * 0.70), h)
cb = Image.open("_rust_wire_before.png").convert("RGB").crop(box)
ca = Image.open("_rust_wire.png").convert("RGB").crop(box)
sz = (cb.width * 2, cb.height * 2)
side = Image.new("RGB", (sz[0] * 2 + 12, sz[1]), (255, 255, 255))
side.paste(cb.resize(sz, Image.NEAREST), (0, 0))
side.paste(ca.resize(sz, Image.NEAREST), (sz[0] + 12, 0))
side.save("_rust_wire_zoom.png")
print("已存 _rust_wire_zoom.png（左 before / 右 after，近景 2x）")
