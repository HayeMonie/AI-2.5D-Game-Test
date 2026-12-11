# -*- coding: utf-8 -*-
import io, re

P = r"D:\GodotProject\warducks\games\duckov\tools\_walkmap.gd"
t = io.open(P, encoding="utf-8").read()
nl = "\r\n" if "\r\n" in t else "\n"
print("newline:", repr(nl), "len", len(t))


def rep(old, new):
    global t
    assert old in t, old[:60]
    t = t.replace(old, new, 1)


rep("Vector3(x, 60.0, z), Vector3(x, -40.0, z)",
    "Vector3(x, _envf(\"WM_RAY_TOP\", FLOOR_RAY_TOP), z), Vector3(x, -12.0, z)")
rep("const CAP_CY := 0.85",
    "const CAP_CY := 0.85" + nl +
    "## 探地射线最高点：压在屋檐底下（屋檐 ~2.9 m），否则会先命中屋顶，\n"
    "## 测出来的\"屋内\"其实是站在屋顶上\n" + "const FLOOR_RAY_TOP := 2.4")
rep("st.intersect_shape(q, 1)" + nl + "\tshape.free()", "st.intersect_shape(q, 1)")

io.open(P, "w", encoding="utf-8", newline="").write(t)
print("patched ok")
