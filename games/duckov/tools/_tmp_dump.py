# -*- coding: utf-8 -*-
import struct, io
p = r"D:\GodotProject\warducks\games\duckov\scenes\world_collision.scn"
b = io.open(p, "rb").read()
x, y, z = 227.7092, 0.005005, -451.5997
trip = struct.pack("<fff", x, y, z)
print("trip", trip.hex(), b.count(trip))
for nm, v in (("x", x), ("y", y), ("z", z)):
    pat = struct.pack("<f", v)
    print(nm, pat.hex(), "count", b.count(pat))
# 也试 float64
tripd = struct.pack("<ddd", x, y, z)
print("tripd count", b.count(tripd))