import struct, sys
P = r"D:\GodotProject\warducks\games\duckov\scenes\world_collision.scn"
data = open(P, "rb").read()
print("size", len(data))
for name, val in [("x", 227.709197998), ("y", 0.005004883), ("z", -451.599670410)]:
    pat = struct.pack("<f", val)
    offs = []
    st = 0
    while True:
        i = data.find(pat, st)
        if i < 0: break
        offs.append(i)
        st = i + 1
        if len(offs) > 40: break
    print(name, val, "hits", len(offs), offs[:20])
    for i in offs[:6]:
        ctx = []
        for k in range(-6, 9):
            o = i + k * 4
            if 0 <= o + 4 <= len(data):
                ctx.append("%.6f" % struct.unpack_from("<f", data, o)[0])
            else:
                ctx.append("x")
        print("   off", i, ctx)