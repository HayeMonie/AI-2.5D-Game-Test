# -*- coding: utf-8 -*-
"""给 bake_level.gd 加"这点为什么没有碰撞"的报告。"""
import io, os

P = r"D:\GodotProject\warducks\games\duckov\tools\bake_level.gd"
t = io.open(P, encoding="utf-8").read()
lines = t.split("\n")
out = []
changed = {}

TAB = "\t"

for i, ln in enumerate(lines):
    out.append(ln)
    s = ln.strip()
    if s == "if fp < MIN_COLLISION_FOOTPRINT:":
        out.append(TAB * 3 + "_log_nosolid(m.name, ab, \"tiny\")")
        changed["tiny"] = True
    elif s == "if not _solid(m, ab, why):":
        out.append(TAB * 3 + "_log_nosolid(m.name, ab, _nosolid_reason(m, ab))")
        changed["nosolid"] = True
    elif s == "if shape == null:":
        out.append(TAB * 4 + "_log_nosolid(m.name, ab, \"nofaces\")")
        changed["nofaces"] = True
    elif s == "if kept.size() < 3:":
        out.append(TAB * 4 + "_log_nosolid(m.name, ab, \"carved_away\")")
        changed["carved"] = True

for k in ("tiny", "nosolid", "nofaces", "carved"):
    if not changed.get(k):
        raise SystemExit("没找到插入点: " + k)

t = "\n".join(out)

# 常量：报告文件
old_const = 'const DOOR_REPORT := "res://_bake_doors.txt"'
new_const = old_const + '\n## 没有碰撞的实例清单（含原因），排查"看得见却撞不上"时直接翻这个文件\nconst NO_COLLISION_REPORT := "res://_nocollision.txt"'
assert old_const in t
t = t.replace(old_const, new_const)

# 变量：新文件的句柄
old_var = 'var _door_log: FileAccess = null'
new_var = old_var + '\nvar _nocollision_log: FileAccess = null'
assert old_var in t
t = t.replace(old_var, new_var)

# _save_scene: BAKE_NO_SAVE=1 时只跑逻辑不落盘
old_save = 'func _save_scene(root_node: Node, path: String) -> void:\n\tvar ps := PackedScene.new()'
new_save = ('func _save_scene(root_node: Node, path: String) -> void:\n'
            '\tif OS.get_environment("BAKE_NO_SAVE") == "1":\n'
            '\t\tprint("[bake] BAKE_NO_SAVE：跳过写盘 %s" % path)\n'
            '\t\treturn\n'
            '\tvar ps := PackedScene.new()')
assert old_save in t
t = t.replace(old_save, new_save)

# 新函数，插到 _log_door 之后（找到下一个顶层 func 之前）
anchor = 'func _log_door(nm: String, box: AABB, ya: float, yb: float, keep: bool,'
assert anchor in t
idx = t.index(anchor)
# 找到从 idx 起下一个 "\nfunc "（其后）：在函数末尾插入
end = t.index("\nfunc ", idx + 1)
helpers = '''
## 这个网格为什么没被烘成碰撞（"" = 应该要有碰撞）
func _nosolid_reason(m: MeshInstance3D, ab: AABB) -> String:
	if _re_ex.search(m.name) != null:
		return "invisible_proxy"
	if _re_door.search(m.name) != null:
		return "door"
	if _re_win.search(m.name) != null:
		return "window"
	var fp: float = maxf(ab.size.x, maxf(ab.size.y, ab.size.z))
	if _re_struct.search(m.name) == null and fp < BIG_PROP_FOOTPRINT:
		return "prop"
	return ""


## 记一笔"这块没有碰撞"，带世界位置，方便定位到具体那堵墙
func _log_nosolid(nm: String, ab: AABB, reason: String) -> void:
	if _nocollision_log == null:
		_nocollision_log = FileAccess.open(NO_COLLISION_REPORT, FileAccess.WRITE)
	if _nocollision_log == null:
		return
	var c: Vector3 = ab.get_center()
	_nocollision_log.store_line("%s|%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f" % [
		reason, nm, c.x, c.y, c.z, ab.size.x, ab.size.y, ab.size.z])
'''
t = t[:end] + "\n" + helpers + t[end:]

io.open(P, "w", encoding="utf-8", newline="").write(t)
print("patched ok")