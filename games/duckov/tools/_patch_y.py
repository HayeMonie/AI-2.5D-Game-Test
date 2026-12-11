# -*- coding: utf-8 -*-
"""地形是本工程单独的 Terrain 节点，不在烘焙出来的碰撞层里，
所以按"探地"决定胶囊高度会大片探空。统一改成贴地固定高度：
人站着的时候胶囊中心大约在 y=1.0（地面 0.1~0.3）。
"""
import io

BASE = r"D:\GodotProject\warducks\games\duckov\tools"

# ---- _cross.gd：线段测试改用固定高度 ----
P = BASE + r"\_cross.gd"
t = io.open(P, encoding="utf-8").read()
t = t.replace('const FLOOR_RAY_TOP := 2.4',
              'const FLOOR_RAY_TOP := 2.4\n## 固定人高：91% 的建筑地坪在 0.0~0.3，\n## 地形碰撞不在烘焙层里，探地经常探空，直接用固定高度更稳\nconst STAND_Y := 1.0')
t = t.replace("\t\t\tvar fy := _floor_y(st, x, z)\n\t\t\tif is_nan(fy):\n\t\t\t\tcontinue\n\t\t\tif _blocked(st, Vector3(x, fy + CAP_CY, z)):",
              "\t\t\tif _blocked(st, Vector3(x, STAND_Y, z)):")
t = t.replace("\t\tvar ya := _floor_y(st, ax, az)\n\t\tvar yb := _floor_y(st, bx, bz)\n",
              "\t\tvar ya := STAND_Y\n\t\tvar yb := STAND_Y\n")
assert "STAND_Y" in t
io.open(P, "w", encoding="utf-8", newline="").write(t)

# ---- _walkmap.gd：格子图改用固定高度 ----
P2 = BASE + r"\_walkmap.gd"
t2 = io.open(P2, encoding="utf-8").read()
t2 = t2.replace("const FLOOR_RAY_TOP := 2.4",
                "const FLOOR_RAY_TOP := 2.4\n## 固定人高，理由同上\nconst STAND_Y := 1.0")
t2 = t2.replace("\t\t\tvar fy := _floor_y(st, x, z)\n\t\t\tfloors[iz * nx + ix] = fy\n\t\t\tif is_nan(fy):\n\t\t\t\tfree[iz * nx + ix] = false\n\t\t\t\tcontinue\n\t\t\tfree[iz * nx + ix] = not _blocked(st, Vector3(x, fy + CAP_CY, z))",
                "\t\t\tfloors[iz * nx + ix] = 0.0\n\t\t\tfree[iz * nx + ix] = not _blocked(st, Vector3(x, STAND_Y, z))")
assert "STAND_Y" in t2
io.open(P2, "w", encoding="utf-8", newline="").write(t2)
print("ok")
