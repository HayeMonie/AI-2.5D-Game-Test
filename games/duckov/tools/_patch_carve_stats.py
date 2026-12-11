# -*- coding: utf-8 -*-
"""给 _build_collision 的开凿路径加统计日志：每个被开凿的实例记一笔面积/三角损失。"""
import io
P = r"D:\GodotProject\warducks\games\duckov\tools\bake_level.gd"
t = io.open(P, encoding="utf-8").read()

old = '''			var before := world_faces.size() / 3
			var kept := _carve(world_faces, prisms_here)
			var dropped := before - kept.size() / 3'''
new = '''			var before := world_faces.size() / 3
			var before_area := _area_sum(world_faces)
			var kept := _carve(world_faces, prisms_here)
			var kept_area := _area_sum(kept)
			_log_carve(m.name, before, kept.size() / 3, before_area, kept_area, prisms_here.size())
			var dropped := before - kept.size() / 3'''
assert old in t
t = t.replace(old, new)

helper = '''

## 三角形面积之和：开凿前后比一下，就知道这一刀到底削掉了多少实体经济
func _area_sum(faces: PackedVector3Array) -> float:
	var sum := 0.0
	var i := 0
	while i + 2 < faces.size():
		sum += 0.5 * ((faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i])).length()
		i += 3
	return sum


## 开凿账：每个被开凿实例记一笔，方便事后查"哪堵墙被削没了"
func _log_carve(nm: String, before: int, kept: int, area_before: float, area_kept: float, prisms_n: int) -> void:
	if _carve_log == null:
		_carve_log = FileAccess.open(CARVE_REPORT, FileAccess.WRITE)
	if _carve_log == null:
		return
	var lost := 100.0
	if area_before > 0.0001:
		lost = 100.0 * (1.0 - area_kept / area_before)
	_carve_log.store_line("%s|%d|%d|%.2f|%.2f|%.1f|%d" % [nm, before, kept, area_before, area_kept, lost, prisms_n])
'''
anchor = '## 这个网格为什么没被烘成碰撞（"" = 应该要有碰撞）'
assert anchor in t
t = t.replace(anchor, helper.strip("\n") + "\n\n" + anchor)

old_const = 'const NO_COLLISION_REPORT := "res://_nocollision.txt"'
new_const = old_const + '\n## 开凿账：每个被开门洞削过的实例损失了多少面积\nconst CARVE_REPORT := "res://_carve.txt"'
assert old_const in t
t = t.replace(old_const, new_const)

old_var = 'var _nocollision_log: FileAccess = null'
new_var = old_var + '\nvar _carve_log: FileAccess = null'
assert old_var in t
t = t.replace(old_var, new_var)

io.open(P, "w", encoding="utf-8", newline="").write(t)
print("ok")