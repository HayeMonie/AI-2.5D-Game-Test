class_name LogiVisualCatalog
extends RefCounted
## 后勤站点的临时占位外观目录。
##
## 这里只负责“把模型放到站点上”：加载、坐标修正、按占地归一化、材质和阴影。
## 站点账本、交互距离和角色规则都不在这里。模型缺失或数据异常时返回 false，
## 调用方继续生成原来的代码几何，保证后勤链路不会因为美术资源而失效。

const USE_SC2_PLACEHOLDERS := true
const ROOT := "res://games/duckov/art/logistics/cs2/"

const MODELS := {
	"field": "field_storage.obj",
	"refinery": "refinery_tanks.obj",
	"factory": "factory.obj",
	"depot": "depot.obj",
	"base": "base.obj",
	"trader": "trader.obj",
}

## 归一化后希望占到的水平尺寸（x, z）。模型高度保持原比例。
const TARGET_SIZE := {
	"field": Vector2(3.4, 3.0),
	"refinery": Vector2(5.2, 4.2),
	"factory": Vector2(6.2, 5.4),
	"depot": Vector2(4.6, 4.2),
	"base": Vector2(5.3, 5.1),
	"trader": Vector2(3.6, 3.4),
}

## 临时模型来源不一，必须额外限制高度，否则窄高楼会被横向尺寸放大成巨型塔。
const TARGET_HEIGHT := {
	"field": 1.8,
	"refinery": 2.6,
	"factory": 3.0,
	"depot": 3.0,
	"base": 4.0,
	"trader": 2.4,
}

## OBJ 是 Z-up；先绕 X 轴转 -90°，再按角色需要的朝向微调。
const YAW_DEG := {
	"field": 0.0,
	"refinery": 0.0,
	"factory": 0.0,
	"depot": 0.0,
	"base": 0.0,
	"trader": 90.0,
}

static var _materials: Dictionary = {}
static var _failed: Dictionary = {}


## 成功时会在 parent 下新增名为 TempModel 的节点并返回 true。
static func attach(parent: Node3D, role: String, zone := "", kind := "") -> bool:
	if not USE_SC2_PLACEHOLDERS or parent == null:
		return false
	if not MODELS.has(role):
		_fail(role, "没有配置角色")
		return false
	var path := ROOT + str(MODELS[role])
	if _failed.has(path):
		return false
	if not ResourceLoader.exists(path):
		_fail(path, "文件不存在")
		return false
	var model := Node3D.new()
	model.name = "Model"
	model.position = Vector3.ZERO
	var yaw := float(YAW_DEG.get(role, 0.0))
	var mesh := load(path) as Mesh
	if mesh != null:
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = mesh
		mi.rotation_degrees = Vector3(-90.0, yaw, 0.0)
		model.add_child(mi)
	else:
		var packed := load(path) as PackedScene
		if packed == null:
			_fail(path, "不是 Mesh 或 PackedScene")
			return false
		var inst := packed.instantiate()
		if not inst is Node3D:
			if inst != null:
				inst.queue_free()
			_fail(path, "实例根不是 Node3D")
			return false
		var scene_model := inst as Node3D
		scene_model.rotation_degrees = Vector3(-90.0, yaw, 0.0)
		model.add_child(scene_model)

	var acc: Array = [AABB(), false]
	_collect_aabb(model, Transform3D.IDENTITY, acc)
	if not bool(acc[1]):
		model.queue_free()
		_fail(path, "没有可用的 MeshInstance3D")
		return false
	var box: AABB = acc[0] as AABB
	if not _finite_box(box):
		model.queue_free()
		_fail(path, "AABB 非有限")
		return false
	var target: Vector2 = TARGET_SIZE.get(role, Vector2(4.0, 4.0)) as Vector2
	var max_height: float = TARGET_HEIGHT.get(role, 6.0) as float
	var kx := target.x / maxf(box.size.x, 0.001)
	var ky := max_height / maxf(box.size.y, 0.001)
	var kz := target.y / maxf(box.size.z, 0.001)
	if not is_finite(kx) or not is_finite(ky) or not is_finite(kz) \
			or kx <= 0.0 or ky <= 0.0 or kz <= 0.0:
		model.queue_free()
		_fail(path, "缩放比无效")
		return false
	var c := box.get_center()
	model.scale = Vector3(kx, ky, kz)
	model.position = Vector3(-c.x * kx, -box.position.y * ky, -c.z * kz)

	var holder := Node3D.new()
	holder.name = "TempModel"
	holder.set_meta("temp_model", path)
	holder.add_child(model)
	parent.add_child(holder)
	_apply_material(holder, role, zone, kind)
	return true


static func _collect_aabb(node: Node, parent_xform: Transform3D, acc: Array) -> void:
	var n3 := node as Node3D
	if n3 == null:
		return
	var xform := parent_xform * n3.transform
	if n3 is VisualInstance3D:
		var vi := n3 as VisualInstance3D
		var box := xform * vi.get_aabb()
		if bool(acc[1]):
			acc[0] = (acc[0] as AABB).merge(box)
		else:
			acc[0] = box
			acc[1] = true
	for child in n3.get_children():
		_collect_aabb(child, xform, acc)


static func _finite_box(box: AABB) -> bool:
	return box.size.x > 0.0 and box.size.y > 0.0 and box.size.z > 0.0 \
		and is_finite(box.size.x) and is_finite(box.size.y) and is_finite(box.size.z) \
		and is_finite(box.position.x) and is_finite(box.position.y) \
		and is_finite(box.position.z)


static func _apply_material(root: Node, role: String, zone: String, kind: String) -> void:
	var mat := _material_for(role, zone, kind)
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null:
			continue
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


static func _material_for(role: String, zone: String, kind: String) -> StandardMaterial3D:
	var key := "%s|%s|%s" % [role, zone, kind]
	if _materials.has(key):
		return _materials[key] as StandardMaterial3D
	var col := _role_color(role, zone, kind)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.metallic = 0.25
	mat.roughness = 0.72
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.vertex_color_use_as_albedo = false
	_materials[key] = mat
	return mat


static func _role_color(role: String, zone: String, kind: String) -> Color:
	var col := Color(0.48, 0.50, 0.54)
	match role:
		"field":
			match kind:
				"scrap":
					col = Color(0.51, 0.33, 0.18)
				"coal":
					col = Color(0.20, 0.21, 0.23)
				"ore":
					col = Color(0.45, 0.47, 0.50)
				"cell":
					col = Color(0.24, 0.58, 0.66)
		"refinery":
			col = Color(0.66, 0.39, 0.17)
		"factory":
			col = Color(0.42, 0.47, 0.28)
		"depot":
			col = Color(0.30, 0.43, 0.54) if zone == "safe" else Color(0.54, 0.45, 0.28)
		"base":
			col = Color(0.34, 0.43, 0.51) if zone == "safe" else Color(0.47, 0.42, 0.29)
		"trader":
			col = Color(0.60, 0.42, 0.23)
	if zone == "safe":
		col = col.lerp(Color(0.42, 0.56, 0.69), 0.12)
	elif zone == "front":
		col = col.lerp(Color(0.54, 0.29, 0.20), 0.18)
	return col


static func _fail(key: String, why: String) -> void:
	if _failed.has(key):
		return
	_failed[key] = true
	push_warning("[logi-visual] %s：%s；回退代码几何" % [key, why])
