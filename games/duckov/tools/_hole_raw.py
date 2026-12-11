# -*- coding: utf-8 -*-
import io, math

PX, PZ, R = 260.8, -523.6, 30.0
with io.open(r"D:\GodotProject\warducks\_hole_audit.txt", encoding="utf-8") as f:
    hdr = f.readline()
    print(hdr.strip())
    for line in f:
        p = line.rstrip("\n").split("|")
        if len(p) < 13:
            continue
        x, y, z = [float(v) for v in p[2].split(",")]
        if math.hypot(x - PX, z - PZ) <= R:
            base = p[4].split("/")[-1]
            if "Moulder" in base or "Shop_02" in base or "Shop_01" in base or "Wall" in base:
                print(line.rstrip("\n"))
