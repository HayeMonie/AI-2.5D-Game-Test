# -*- coding: utf-8 -*-
import os, sys
from PIL import Image

TOOLS = r"D:\GodotProject\warducks\games\duckov\tools"
src = sys.argv[1]
out = sys.argv[2]
box = tuple(int(v) for v in sys.argv[3].split(","))          # x0,y0,x1,y1
scale = int(sys.argv[4]) if len(sys.argv) > 4 else 2

im = Image.open(src).convert("RGB")
W, H = im.size
print("size", W, H)
crop = im.crop(box)
res = crop.resize((crop.size[0] * scale, crop.size[1] * scale), Image.NEAREST)
p = os.path.join(TOOLS, out)
res.save(p)
print(p, res.size)
