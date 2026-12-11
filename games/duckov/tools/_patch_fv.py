# -*- coding: utf-8 -*-
import io

P = r"D:\GodotProject\warducks\games\duckov\tools\_frameview.gd"
t = io.open(P, encoding="utf-8").read()
old = '(p[0] as String).replace("|", "")[:24]'
new = '(p[0] as String).replace("|", "").substr(0, 24)'
assert old in t
t = t.replace(old, new)
io.open(P, "w", encoding="utf-8", newline="").write(t)
print("ok")
