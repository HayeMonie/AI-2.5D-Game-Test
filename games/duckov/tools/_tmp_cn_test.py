# -*- coding: utf-8 -*-
import io
s = u"测试中文 椭圆"
p = r"D:\GodotProject\warducks\games\duckov\tools\_tmp_cn_out.txt"
io.open(p, "w", encoding="utf-8", newline="\n").write(s)
print("ok")
