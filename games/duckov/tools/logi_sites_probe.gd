extends SceneTree
## 后勤站点落地探针：把布局表里每个点拿到**真实主场景**里打射线，确认：
##   1) 圆心站得住（射线打得着地面，且不是屋顶/水面）；
##   2) 半径 2.5 m 的四个角也站得住（实体不会一半悬空）；
##   3) 同队站点两两间距 ≥ 6 m（不会互相穿模）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/logi_sites_probe.gd
##
## 有站不住的点就打印"建议点"（±12 m 螺旋搜索里最近的合格点），
## 退出码 1；全过退出码 0。两队镜像布局就是靠它校正落点的。

const MAIN := "res://games/duckov/scenes/main.tscn"
const LAYOUT := "res://games/duckov/data/logi_sites_v2_level34.tres"
## 等主场景碰撞落定（和 rust_zone_scan 一个口径）
const WAIT := 30
## 站点实际占地半径：实体底座别一半压空
const FOOT := 2.5
## 圆心比地形高出多少还算站得住（超过一层楼 = 压到屋顶）
const STAND_GAP := 3.0
const MIN_GAP := 6.0
const SEARCH_MAX := 12.0

var _frames := 0
var _done := false


func _initialize() -> void:
	var ps := load(MAIN) as PackedScene
	if ps == null:
		print("[probe] 读不到主场景 %s" % MAIN)
		quit(1)
		return
	root.add_child(ps.instantiate())


func _physics_process(_d: float) -> bool:
	if _done:
		return true
	_frames += 1
	if _frames < WAIT:
		return false
	_done = true
	_run()
	quit(0 if _fails == 0 else 1)
	return true


var _fails := 0


func _run() -> void:
	var res := load(LAYOUT) as LogiSitesV2
	if res == null:
		print("[probe] 读不到布局表 %s" % LAYOUT)
		_fails += 1
		return
	var space := root.get_world_3d().direct_space_state
	print("[probe] 布局 %s：%d 个点" % [res.display_name, res.count()])
	var placed: Array[Dictionary] = []
	for e in res.entries:
		var d := e as Dictionary
		var id := str(d.get("id", ""))
		var p := d.get("pos", Vector2.ZERO) as Vector2
		var faction := str(d.get("faction", ""))
		var y := _ground(space, p)
		var ok := not is_nan(y) and _footprint_ok(space, p, y)
		if ok:
			print("[probe] PASS  %-16s (%.0f, %.0f) y=%.2f  faction=%s" % [
				id, p.x, p.y, y, faction if faction != "" else "shared"])
			placed.append({"id": id, "pos": p, "faction": faction})
			continue
		_fails += 1
		var sug := _suggest(space, p)
		if sug == Vector2.INF:
			print("[probe] FAIL  %-16s (%.0f, %.0f) 12 m 内也找不到能站的点" % [
				id, p.x, p.y])
		else:
			print("[probe] FAIL  %-16s (%.0f, %.0f) 建议改为 (%.0f, %.0f)" % [
				id, p.x, p.y, sug.x, sug.y])
	# 同队间距
	for i in placed.size():
		for j in range(i + 1, placed.size()):
			var a := placed[i] as Dictionary
			var b := placed[j] as Dictionary
			if str(a["faction"]) != str(b["faction"]):
				continue
			if str(a["faction"]) == "":
				continue
			var dist := (a["pos"] as Vector2).distance_to(b["pos"] as Vector2)
			if dist < MIN_GAP:
				_fails += 1
				print("[probe] FAIL  间距 %s↔%s = %.1f m（要求 ≥ %.0f）" % [
					str(a["id"]), str(b["id"]), dist, MIN_GAP])
	print("[probe] 结论：%d 个点，失败 %d 项" % [res.count(), _fails])


func _ground(space: PhysicsDirectSpaceState3D, p: Vector2) -> float:
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, 300.0, p.y), Vector3(p.x, -200.0, p.y))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return float((hit["position"] as Vector3).y)


## 圆心 + 四角都站得住，且四角和圆心的高差不超过一层楼
func _footprint_ok(space: PhysicsDirectSpaceState3D, p: Vector2, y: float) -> bool:
	for off in [Vector2(-FOOT, -FOOT), Vector2(FOOT, -FOOT),
			Vector2(-FOOT, FOOT), Vector2(FOOT, FOOT)]:
		var gy := _ground(space, p + off)
		if is_nan(gy) or absf(gy - y) > STAND_GAP:
			return false
	return true


## 螺旋找最近的合格点（先近后远，16 个方向）
func _suggest(space: PhysicsDirectSpaceState3D, p: Vector2) -> Vector2:
	var r := 2.0
	while r <= SEARCH_MAX + 0.001:
		for i in 16:
			var a := TAU * float(i) / 16.0
			var q := p + Vector2(cos(a), sin(a)) * r
			var y := _ground(space, q)
			if not is_nan(y) and _footprint_ok(space, q, y):
				return Vector2(roundf(q.x), roundf(q.y))
		r += 2.0
	return Vector2.INF
