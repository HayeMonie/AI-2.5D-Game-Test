extends Node3D
## 已废弃：临时平板基底（scenes/ground_base.tscn）已被 Terrain 取代，
## 覆盖率 / 落点验收改用 verify_terrain.tscn。这里保留但改成按地形高度判定。
## 验证"防掉虚空"基底：
##   1) 打印基底碰撞盒的世界顶面高度与尺寸；
##   2) 全图 XZ 网格向下打射线，统计"脚下有地板"的覆盖率（加基底前只有 3%）；
##   3) 把角色丢到几个远离出生点的位置，确认它落在基底上而不是一直下坠。
## 用法: godot --headless --path <proj> res://games/duckov/tools/verify_ground.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const STEP := 64.0
const X0 := -426.0
const X1 := 1458.0
const Z0 := -1346.0
const Z1 := 918.0
const FROM_Y := 140.0
const TO_Y := -140.0
const DROP_Y := 20.0
const HOLD_FRAMES := 120
const BASE_TOP := -0.5

var _player: Player = null
var _spots: Array[Vector3] = []
var _index := 0
var _timer := 0
var _space := RID()
var _bodies: Array[RID] = []
var _terrain: Node3D = null


func _ready() -> void:
	var inst := (load(MAIN) as PackedScene).instantiate()
	add_child(inst)
	_player = inst.get_node("Player") as Player
	_terrain = inst.get_node_or_null("Terrain") as Node3D
	_describe_base(_terrain as StaticBody3D)
	_build_space(inst)
	_ray_scan()
	var s := _player.global_position
	_spots = [
		s, s + Vector3(150.0, 0.0, 0.0), s + Vector3(-260.0, 0.0, 180.0),
		Vector3(950.0, 0.0, -1150.0), Vector3(-150.0, 0.0, 700.0),
		Vector3(1300.0, 0.0, 400.0),
	]
	print("[verify] --- drop tests (%d spots, %d frames each) ---" % [
		_spots.size(), HOLD_FRAMES])


func _physics_process(_delta: float) -> void:
	if _index >= _spots.size():
		return
	_timer += 1
	if _timer == 1:
		var p: Vector3 = _spots[_index]
		_player.global_position = Vector3(p.x, DROP_Y, p.z)
		_player.velocity = Vector3.ZERO
	elif _timer >= HOLD_FRAMES:
		var y: float = _player.global_position.y
		var spot: Vector3 = _spots[_index]
		var gy: float = _terrain.height_at(spot.x, spot.z) if _terrain != null else BASE_TOP
		var on_base: bool = absf(y - gy) < 0.8
		var ok: bool = _player.is_on_floor() and y > -20.0
		print("[verify] spot%d %s y=%8.3f on_floor=%s on_base=%s -> %s" % [
			_index, str(_spots[_index]), y, str(_player.is_on_floor()),
			str(on_base), "PASS" if ok else "FAIL"])
		_index += 1
		_timer = 0
		if _index >= _spots.size():
			_free_space()
			get_tree().quit(0)


func _describe_base(gb: StaticBody3D) -> void:
	if gb == null:
		print("[verify] GroundBase/Terrain missing!")
		return
	if gb.has_method("height_at"):
		print("[verify] 地形高度场 %s" % str(gb.get("data")))
		return
	for c in gb.get_children():
		var cs := c as CollisionShape3D
		if cs == null:
			continue
		var box := cs.shape as BoxShape3D
		if box == null:
			continue
		var top: Vector3 = gb.global_transform * cs.transform * Vector3(0.0, box.size.y * 0.5, 0.0)
		print("[verify] base shape size=%s surface_y=%.3f center_xz=(%.1f, %.1f)" % [
			str(box.size), top.y, gb.global_position.x, gb.global_position.z])


func _ray_scan() -> void:
	var st: PhysicsDirectSpaceState3D = PhysicsServer3D.space_get_direct_state(_space)
	var nx: int = int((X1 - X0) / STEP) + 1
	var nz: int = int((Z1 - Z0) / STEP) + 1
	var hit := 0
	var lowest := 1e9
	var on_base := 0
	for ix in range(nx):
		for iz in range(nz):
			var x: float = X0 + float(ix) * STEP
			var z: float = Z0 + float(iz) * STEP
			var q := PhysicsRayQueryParameters3D.create(
				Vector3(x, FROM_Y, z), Vector3(x, TO_Y, z))
			var r := st.intersect_ray(q)
			if r.is_empty():
				continue
			hit += 1
			var p: Vector3 = r["position"] as Vector3
			if p.y < lowest:
				lowest = p.y
			if absf(p.y - BASE_TOP) < 0.05:
				on_base += 1
	print("[verify] ray samples=%d covered=%d (%.0f%%) lowest_hit_y=%.2f" % [
		nx * nz, hit, 100.0 * float(hit) / float(nx * nz), lowest])
	print("[verify] samples landing exactly on the base: %d" % on_base)


func _build_space(inst: Node) -> void:
	_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(_space, true)
	_collect_bodies(inst)
	print("[verify] temp bodies=%d" % _bodies.size())


func _collect_bodies(n: Node) -> void:
	if n is StaticBody3D:
		var sb := n as StaticBody3D
		for c in sb.get_children():
			var cs := c as CollisionShape3D
			if cs == null or cs.shape == null:
				continue
			var b := PhysicsServer3D.body_create()
			PhysicsServer3D.body_set_mode(b, PhysicsServer3D.BODY_MODE_STATIC)
			PhysicsServer3D.body_set_space(b, _space)
			PhysicsServer3D.body_add_shape(
				b, cs.shape.get_rid(), sb.global_transform * cs.transform, false)
			_bodies.append(b)
	for c in n.get_children():
		_collect_bodies(c)


func _free_space() -> void:
	for b in _bodies:
		PhysicsServer3D.free_rid(b)
	_bodies.clear()
	if _space.is_valid():
		PhysicsServer3D.free_rid(_space)
		_space = RID()
