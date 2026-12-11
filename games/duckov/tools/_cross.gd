extends SceneTree
## 穿墙测试：给定若干条 起点->终点 的行走线段，沿路按 0.2 m 走一步，
## 每一步都用和角色同尺寸的胶囊问物理空间"这里站不站得下"。
## 全程站得下 = 走得过去（OPEN），否则报告在哪一步被挡住。
##
##   CROSS_SEG="x0,z0,x1,z1;x0,z0,x1,z1;..."
##   godot --headless --path D:\GodotProject\warducks --script res://games/duckov/tools/_cross.gd

const COLLISION := "res://games/duckov/scenes/level34_collision.scn"
const CAP_R := 0.35
const CAP_H := 1.4
const CAP_CY := 0.85
const FLOOR_RAY_TOP := 2.4
## 固定人高：91% 的建筑地坪在 0.0~0.3，
## 地形碰撞不在烘焙层里，探地经常探空，直接用固定高度更稳
const STAND_Y := 1.0
const WALK_STEP := 0.2

var _frame := 0
var _shape: CapsuleShape3D = null


func _initialize() -> void:
	_shape = CapsuleShape3D.new()
	_shape.radius = CAP_R
	_shape.height = CAP_H
	root.add_child((load(COLLISION) as PackedScene).instantiate())


func _physics_process(_delta: float) -> bool:
	_frame += 1
	if _frame < 8:
		return false
	var st := root.get_world_3d().direct_space_state
	if st == null:
		quit(1)
		return true
	_run(st)
	quit(0)
	return true


func _floor_y(st: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, FLOOR_RAY_TOP, z), Vector3(x, -12.0, z))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := st.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return (hit["position"] as Vector3).y


func _blocked(st: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _shape
	q.transform = Transform3D(Basis.IDENTITY, p)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.margin = 0.02
	return not st.intersect_shape(q, 1).is_empty()


func _run(st: PhysicsDirectSpaceState3D) -> void:
	var raw := OS.get_environment("CROSS_SEG")
	if raw.is_empty():
		print("[cross] CROSS_SEG 为空")
		return
	for item in raw.split(";", false):
		var p := (item as String).split(",", false)
		if p.size() < 4:
			continue
		var ax := float(p[0])
		var az := float(p[1])
		var bx := float(p[2])
		var bz := float(p[3])
		var ya := STAND_Y
		var yb := STAND_Y
		if is_nan(ya) or is_nan(yb):
			print("[cross] (%.1f,%.1f)->(%.1f,%.1f) 端点探不到地面" % [ax, az, bx, bz])
			continue
		var total: float = Vector2(bx - ax, bz - az).length()
		var n: int = maxi(1, int(round(total / WALK_STEP)))
		var first_hit := -1.0
		var last_free := -1.0
		for i in range(n + 1):
			var t := float(i) / float(n)
			var x := lerpf(ax, bx, t)
			var z := lerpf(az, bz, t)
			if _blocked(st, Vector3(x, STAND_Y, z)):
				if first_hit < 0.0:
					first_hit = t
			else:
				last_free = t
		if first_hit < 0.0:
			print("[cross] OPEN   (%.1f,%.1f)y=%.2f -> (%.1f,%.1f)y=%.2f" % [ax, az, ya, bx, bz, yb])
		else:
			print("[cross] BLOCKED(%.1f,%.1f)y=%.2f -> (%.1f,%.1f)y=%.2f  第一处被挡 %.0f%%  最后通畅 %.0f%%" % [
				ax, az, ya, bx, bz, yb, first_hit * 100.0, last_free * 100.0])
