extends Node3D
## SC2 剪影占位模型的"看台"：把 assets/sc2/units/ 下所有导出的 glTF 摆成网格，
## 统一按目标身高缩放、脚底贴地、转同一个偏航角，用来核对比例 / 朝向 / 尺寸。
##
## 为什么不塞进 enemy_test：这里要看的是"模型本身对不对"，不需要地形 / 噪音 /
## 玩家，跑一次不到两秒；混进主场景测试反而每次开机都多一排怪。
##
## 用法：
##   godot --path D:\GodotProject\warducks --rendering-driver d3d12 \
##         --script D:/GodotProject/_diag/sc2_shot.gd -- --out=D:/x.png [--rust]

const UNIT_DIR := "res://assets/sc2/units/"
const MANIFEST := "res://assets/sc2/units/_manifest.json"
const SPACING := 4.2
const COLS := 6

## 导出脚本已经烘了 Z-up -> Y-up，但"正面朝哪根轴"得看原始模型；
## 先在检查器里试这个值，定下来之后写进 _manifest.json 逐模型标。
@export var yaw_degrees := 0.0
## 顺带摆一排真正的锈潮单位（走 attach_model 那条集成路径），验证能落地
@export var with_rust := false

const RUST_ROW := [
	["Butcher", "res://games/duckov/scenes/rust_butcher.tscn", "Hydralisk_H1", 1.70],
	["Gnawer", "res://games/duckov/scenes/rust_gnawer.tscn", "Zergling_Z1", 1.05],
	["Husk", "res://games/duckov/scenes/rust_husk.tscn", "Marine_M1", 1.80],
]

var _center := Vector3.ZERO


func _ready() -> void:
	_build_ground()
	_build_lights()
	_build_yard()
	if with_rust:
		_build_rust_row()
	_place_camera()


# ---------------------------------------------------------------- 场地

func _build_ground() -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	var pm := PlaneMesh.new()
	pm.size = Vector2(400.0, 400.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.13, 0.15)
	mat.roughness = 1.0
	mi.material_override = mat
	mi.mesh = pm
	add_child(mi)
	# 锈潮单位是 CharacterBody3D，没有地板会直接穿下去
	var body := StaticBody3D.new()
	body.name = "Floor"
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	cs.shape = box
	cs.position = Vector3(0.0, -0.5, 0.0)
	body.add_child(cs)
	add_child(body)


func _build_lights() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-42.0, 35.0, 0.0)
	sun.light_energy = 2.4
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.name = "Fill"
	fill.rotation_degrees = Vector3(-18.0, -145.0, 0.0)
	fill.light_energy = 0.9
	add_child(fill)
	var env := WorldEnvironment.new()
	env.name = "Env"
	var e := Environment.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.34, 0.37, 0.44)
	e.ambient_light_energy = 0.9
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.05, 0.06, 0.08)
	env.environment = e
	add_child(env)


func _place_camera() -> void:
	var cam := Camera3D.new()
	cam.name = "YardCamera"
	cam.fov = 45.0
	cam.near = 0.05
	cam.far = 500.0
	add_child(cam)
	# _ready 里节点刚进树，look_at() 会报 "Node not inside tree"，用带位置的那个
	cam.look_at_from_position(_center + Vector3(0.0, 7.5, 16.0),
		_center + Vector3(0.0, 1.2, 0.0), Vector3.UP)
	cam.make_current()


# ---------------------------------------------------------------- 摆放

func _build_yard() -> void:
	var man := _read_manifest()
	var names: Array = man.keys()
	names.sort()
	var rows := ceili(float(names.size()) / float(COLS))
	_center = Vector3((COLS - 1) * SPACING * 0.5, 0.0, (rows - 1) * SPACING * 0.5)
	for i in names.size():
		var nm := String(names[i])
		var e: Dictionary = man[nm]
		var x := float(i % COLS) * SPACING
		var z := float(i / COLS) * SPACING
		_mount(nm, float(e.get("height", 1.5)), x, z, "Yard")


func _build_rust_row() -> void:
	var i := 0
	for row in RUST_ROW:
		var label := String(row[0])
		var scene_path := String(row[1])
		var model := String(row[2])
		var h := float(row[3])
		var ps := load(scene_path) as PackedScene
		if ps == null:
			push_error("[yard] 锈潮场景载不进来：%s" % scene_path)
			continue
		var unit := ps.instantiate() as RustUnit
		if unit == null:
			continue
		unit.name = "Rust_%s" % label
		add_child(unit)
		unit.place_at(Vector3(float(i) * 4.0 - 4.0, 1.5, -6.0))
		unit.rotation.y = deg_to_rad(yaw_degrees)
		unit.attach_model(label, h, UNIT_DIR + model + ".gltf")
		print("[yard] 锈潮 %-8s -> %s  目标 %.2f m" % [label, model, h])
		i += 1


## 挂一个模型到 (x, z)，并把它实测出来的尺寸打出来 —— 目标身高对不对，
## 光看画面不够，得有数字。
func _mount(nm: String, target_h: float, x: float, z: float, prefix: String) -> Node3D:
	var pivot := RustUnit.attach_resource(self, UNIT_DIR + nm + ".gltf",
		target_h, deg_to_rad(yaw_degrees))
	if pivot == null:
		return null
	pivot.name = "%s_%s" % [prefix, nm]
	pivot.position = Vector3(x, 0.0, z)
	# 先量再装饰：名字牌和小棍会混进合盒，量出来的就不是模型本身的尺寸了
	var box := RustUnit.model_box_of(pivot)
	_decorate(pivot, nm, target_h)
	print("[yard] %-14s 目标 %5.2f m  实测 宽 %5.2f 深 %5.2f 高 %5.2f  底 y=%6.3f 顶 y=%6.3f" % [
		nm, target_h, box.size.x, box.size.z, box.size.y, box.position.y, box.end.y])
	return pivot


func _dump_meshes(pivot: Node3D) -> void:
	for n in RustUnit.descendants_of(pivot):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var b: AABB = RustUnit.local_transform_of(mi, pivot) * mi.mesh.get_aabb()
		print("[yard]     mesh %-22s aabb size=%s pos=%s" % [
			mi.name, str(b.size), str(b.position)])


## 名字牌 + 一根指向宿主 +Z 的黄色小棍：模型"正面"到底朝哪，一眼看得出来。
func _decorate(pivot: Node3D, nm: String, target_h: float) -> void:
	var lb := Label3D.new()
	lb.name = "Tag"
	lb.text = "%s\n%.2f m" % [nm, target_h]
	lb.font_size = 26
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.modulate = Color(0.9, 0.95, 1.0)
	lb.position = Vector3(0.0, target_h + 0.45, 0.0)
	pivot.add_child(lb)

	var nose := MeshInstance3D.new()
	nose.name = "ForwardNose"
	var bm := BoxMesh.new()
	bm.size = Vector3(0.09, 0.09, 0.75)
	nose.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.82, 0.2)
	m.emission_enabled = true
	m.emission = Color(1.0, 0.82, 0.2)
	m.emission_energy_multiplier = 1.5
	nose.material_override = m
	nose.position = Vector3(0.0, 0.06, 0.75)
	pivot.add_child(nose)


func _read_manifest() -> Dictionary:
	var f := FileAccess.open(MANIFEST, FileAccess.READ)
	if f == null:
		push_error("[yard] 读不到清单：%s（先跑 _a_export.py 生成）" % MANIFEST)
		return {}
	var txt := f.get_as_text()
	f.close()
	var v: Variant = JSON.parse_string(txt)
	return (v as Dictionary) if v is Dictionary else {}
