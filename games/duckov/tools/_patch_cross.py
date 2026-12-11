# -*- coding: utf-8 -*-
import io

P = r"D:\GodotProject\warducks\games\duckov\tools\_cross.gd"
t = io.open(P, encoding="utf-8").read()
reps = [
    ("var total := Vector2(bx - ax, bz - az).length()",
     "var total: float = Vector2(bx - ax, bz - az).length()"),
    ("var n := max(1, int(round(total / WALK_STEP)))",
     "var n: int = maxi(1, int(round(total / WALK_STEP)))"),
    ("for i in range(n + 1):",
     "for i in range(n + 1):"),
]
for a, b in reps:
    assert a in t, a
    t = t.replace(a, b)
io.open(P, "w", encoding="utf-8", newline="").write(t)
print("ok")
