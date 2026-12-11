# -*- coding: utf-8 -*-
import os
from PIL import Image

SRC = r"C:\Users\adrianxia\.magiclomix\runtime\images\s-bXAGRR\image-prepared\6dfab8a583752fb48d6a232bb20995cbba4b72f812fb08c417b7fedbd4c9a10d.webp"
OUT = r"D:\GodotProject\warducks\games\duckov\tools"
im = Image.open(SRC)
W, H = im.size
im.crop((W - 420, 0, W, 420)).save(os.path.join(OUT, "_u_minimap.png"))

mp = Image.open(r"D:\GodotProject\warducks\games\duckov\art\level\map_level34.png")
print("map size", mp.size, mp.mode)
mp.convert("RGB").resize((512, int(512 * mp.size[1] / mp.size[0]))).save(os.path.join(OUT, "_u_map_small.png"))
print("ok")
