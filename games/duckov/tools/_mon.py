# -*- coding: utf-8 -*-
"""把用户截图和引擎渲染图并排拼起来，方便逐处比对。"""
import os, sys
from PIL import Image

TOOLS = r"D:\GodotProject\warducks\games\duckov\tools"
SRC = r"C:\Users\adrianxia\.magiclomix\runtime\images\s-bXAGRR\image-prepared\6dfab8a583752fb48d6a232bb20995cbba4b72f812fb08c417b7fedbd4c9a10d.webp"

a = Image.open(SRC).convert("RGB")
b = Image.open(sys.argv[1]).convert("RGB")
w = 900
ar = lambda im: Image.Image.resize
a2 = a.resize((w, int(w * a.size[1] / a.size[0])))
b2 = b.resize((w, int(w * b.size[1] / b.size[0])))
out = Image.new("RGB", (a2.size[0] + b2.size[0], max(a2.size[1], b2.size[1])), (20, 20, 24))
out.paste(a2, (0, 0))
out.paste(b2, (a2.size[0], 0))
p = os.path.join(TOOLS, "_u_montage.png")
out.save(p)
print(p, out.size)
