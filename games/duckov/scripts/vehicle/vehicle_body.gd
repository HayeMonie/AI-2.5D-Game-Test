extends RefCounted
## 载具外观层：按档位加载正式拼装资源，生成车身碰撞盒并处理残骸外观。
##
## 从 `vehicle.gd` 原样搬出（乙线 V-31~V-38 要往车身加状态，`vehicle.gd` 得守 600 行）。
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`；`_body` / `_glass` 仍挂在车身上
## （`VehicleFX` 直接读）。对外入口 `Vehicle.apply_wreck()` 保留在车身上转发。
## 下方几何与旧 FBX 仅作没有配置或没有可用模型资源时的回退。

const VehicleDrive := preload("res://games/duckov/scripts/vehicle/vehicle_drive.gd")
const FleetDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
const JetExterior := preload("res://games/duckov/scripts/vehicle/jet_r02_envelope.gd")

## V-56 ｜ 直升机真实资产（FBX，贴图外置）。文件缺失时自动退回占位几何体，
## 这样没带资产的机器 / CI 不会因为一个资源挂掉。
const HELI_ASSET := "res://games/duckov/art/vehicle/heli_transport.fbx"
const HELI_ASSET_LOD1 := "res://games/duckov/art/vehicle/heli_transport_lod1.fbx"
## LOD 切换距离（米）。俯视机位下 55 m 外机身只占几个像素，换 LOD1 看不出来。
const HELI_LOD_DIST := 55.0

## V-47 ｜ 关卡车辆网格（AssetStudio 导出的 .obj）导入后是纯 Mesh、不带 mtl，
## 材质按 obj basename 从 LevelMaterialLib 取（world_materials.tres 全量覆盖）。
const LEVEL_MATERIAL_LIB := "res://games/duckov/art/level/materials/world_materials.tres"


static func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.75
	return m


static func _box(size: Vector3, color: Color, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = _mat(color)
	mi.position = pos
	return mi


static func _cyl(radius: float, height: float, color: Color, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = radius
	c.bottom_radius = radius
	c.height = height
	mi.mesh = c
	mi.material_override = _mat(color)
	mi.position = pos
	mi.rotation.z = PI * 0.5
	return mi


static func build_visual(v) -> void:
	# BUG.20 ｜ 一辆车只建一次视觉根节点。重复收到名册 / 位姿包时只记跳过，
	# 绝不重新 add_child 出第二套 Body（重复挂树正是整车闪烁的本地放大器）。
	if v._body != null and is_instance_valid(v._body):
		v.visual_build_skips += 1
		return
	v.visual_build_count += 1
	var body := Node3D.new()
	body.name = "Body"
	v.add_child(body)
	v.visual_tree_attach_count += 1
	v._body = body
	var def: Dictionary = v.def
	var model := _attach_model(v, body, str(def.get("body_model", "")))
	if model != null:
		apply_model_materials(model, def)
		return
	var l := float(def.get("length", 3.2))
	var w := float(def.get("width", 1.8))
	var h := float(def.get("height", 1.3))
	var wr := float(VehicleDrive.WHEEL_RADIUS)
	var pal := def.get("palette", {}) as Dictionary
	var body_c := pal.get("body", Color(0.4, 0.5, 0.7)) as Color
	var hi_c := pal.get("hi", Color(0.6, 0.7, 0.9)) as Color
	var lo_c := pal.get("lo", Color(0.2, 0.3, 0.5)) as Color
	var glass_c := pal.get("glass", Color(0.66, 0.77, 0.85)) as Color
	var dark := Color(0.12, 0.12, 0.14)

	if v.def_id == "vehicle_moto":
		body.add_child(_box(Vector3(0.34, 0.30, l * 0.72), body_c, Vector3(0.0, 0.72, 0.0)))
		body.add_child(_box(Vector3(0.30, 0.16, 0.5), hi_c, Vector3(0.0, 0.92, -0.1)))
		body.add_child(_cyl(wr, 0.20, dark, Vector3(0.0, wr, l * 0.32)))
		body.add_child(_cyl(wr, 0.20, dark, Vector3(0.0, wr, -l * 0.32)))
		body.add_child(_box(Vector3(0.06, 0.5, 0.06), lo_c, Vector3(0.0, 1.05, l * 0.34)))
		body.add_child(_box(Vector3(0.34, 0.06, 0.10), Color(1.0, 0.91, 0.63),
			Vector3(0.0, 0.78, l * 0.44)))
		return

	# V-65 ｜ 固定翼（喷气机）早退：三角翼占位，绝不套直升机的 FBX / 旋翼 /
	# 滑橇。⚠ 必须放在下面的 heli 分支**之前** —— jet 也带非空 `flight` 段
	# （那是飞行器标记），不早退就会命中 heli 判断、被安上 Rotor 与尾桨。
	# 顶层 `fixed_wing` 是分流开关，与 `VehicleJet.is_fixed_wing()` 同源。
	if bool(def.get("fixed_wing", false)):
		_build_jet_placeholder(v, body, l, w, h, body_c, hi_c, lo_c, glass_c, dark)
		return

	# V-56 ｜ 直升机占位机体（首版几何体，真实资产后补）：
	# 机身盒 + 座舱玻璃 + 尾梁 + 尾桨 + 旋翼盘 + 两条滑橇。
	# ⚠ 旋翼节点必须叫 `Rotor`：`vehicle_flight.gd` 按名字找它转。
	# ⚠ 尺寸只从档位表 length/width/height 来，真模型替换时这三个值不变，
	#   所以外观可以整个换掉而碰撞盒与座位锚点不受影响。
	if (v.def.get("flight", {}) as Dictionary).is_empty() == false:
		# V-56 ｜ 真实资产优先；缺文件就继续走下面的占位几何体。
		if _build_heli_asset(v, body):
			return
		var rotor_y := h + 0.35
		body.add_child(_box(Vector3(w, h * 0.55, l * 0.52), body_c,
			Vector3(0.0, h * 0.5 + 0.45, 0.0)))
		var cabin := _box(Vector3(w * 0.82, h * 0.30, l * 0.30), glass_c,
			Vector3(0.0, h * 0.72, l * 0.22))
		v._glass = cabin
		body.add_child(cabin)
		# 尾梁 + 尾桨
		body.add_child(_box(Vector3(w * 0.22, h * 0.22, l * 0.55), body_c,
			Vector3(0.0, h * 0.55, -l * 0.42)))
		body.add_child(_cyl(h * 0.22, 0.08, dark, Vector3(w * 0.14, h * 0.70, -l * 0.66)))
		# 滑橇：直升机落地靠它，视觉上也是"贴地没贴地"的第一眼判据
		for skid in [-1.0, 1.0]:
			body.add_child(_box(Vector3(0.12, 0.10, l * 0.60), lo_c,
				Vector3(skid * w * 0.42, 0.05, 0.0)))
			body.add_child(_box(Vector3(0.08, 0.42, 0.08), lo_c,
				Vector3(skid * w * 0.42, 0.28, l * 0.16)))
			body.add_child(_box(Vector3(0.08, 0.42, 0.08), lo_c,
				Vector3(skid * w * 0.42, 0.28, -l * 0.16)))
		# 旋翼：薄圆盘（只做视觉旋转，不进碰撞）
		var rotor := MeshInstance3D.new()
		rotor.name = "Rotor"
		var disc := CylinderMesh.new()
		disc.top_radius = l * 0.62
		disc.bottom_radius = l * 0.62
		disc.height = 0.06
		rotor.mesh = disc
		rotor.material_override = _mat(lo_c)
		rotor.position = Vector3(0.0, rotor_y, 0.0)
		body.add_child(rotor)
		body.add_child(_box(Vector3(0.14, rotor_y - h * 0.5, 0.14), dark,
			Vector3(0.0, rotor_y * 0.5 + h * 0.5, 0.0)))
		return

	var body_h := maxf(h - wr * 2.0, 0.35)
	var body_y := wr + body_h * 0.5
	body.add_child(_box(Vector3(w, body_h, l), body_c, Vector3(0.0, body_y, 0.0)))
	var cabin_h := maxf(h * 0.40, 0.35)
	var glass := _box(Vector3(w * 0.86, cabin_h, l * 0.52), glass_c,
		Vector3(0.0, wr + body_h + cabin_h * 0.5, -l * 0.04))
	if bool(def.get("glass", true)):
		v._glass = glass
	body.add_child(glass)
	body.add_child(_box(Vector3(w * 0.88, 0.08, l * 0.54), hi_c,
		Vector3(0.0, wr + body_h + cabin_h, -l * 0.04)))
	# 引擎盖高光 + 车尾暗面，让俯视时车头车尾一眼能分出来
	body.add_child(_box(Vector3(w * 0.9, 0.04, l * 0.22), hi_c,
		Vector3(0.0, wr + body_h, l * 0.36)))
	body.add_child(_box(Vector3(w * 0.9, 0.04, l * 0.16), lo_c,
		Vector3(0.0, wr + body_h, -l * 0.40)))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			body.add_child(_cyl(wr, 0.26, dark,
				Vector3(sx * (w * 0.5 - 0.02), wr, sz * l * 0.32)))
	# 前大灯（+Z 是车头）
	for sx2 in [-1.0, 1.0]:
		body.add_child(_box(Vector3(0.16, 0.10, 0.06), Color(1.0, 0.91, 0.63),
			Vector3(sx2 * w * 0.32, wr + body_h * 0.6, l * 0.5)))
	if def.get("hardpoint", {}) != null and not (def.get("hardpoint", {}) as Dictionary).is_empty():
		var roof := wr + body_h + cabin_h
		body.add_child(_box(Vector3(0.42, 0.30, 0.42), lo_c, Vector3(0.0, roof + 0.15, l * 0.05)))
		body.add_child(_box(Vector3(0.12, 0.12, 1.1), dark, Vector3(0.0, roof + 0.22, l * 0.28)))


## V-65 ｜ 喷气机三角翼占位（首版几何体，真实资产后补）。
## 机身细长 + 两片后掠主翼 + 单垂尾 + 平尾 + 座舱盖 + 尾喷口，全是 BoxMesh
## 拼的楔形近似：俯视能一眼和直升机的大圆盘旋翼区分开。
## ⚠ 尺寸只从档位表 length/width/height 来；`v._glass` 仍指座舱盖，供
##   `VehicleFX` 的裂纹替换（跟地面车 / heli 同一个契约）。
## ⚠ 不建任何 `Rotor` 节点：jet 不进 `VehicleFlight._spin_rotor()`。
static func _build_jet_placeholder(v, body: Node3D, l: float, w: float, h: float,
		body_c: Color, hi_c: Color, lo_c: Color, glass_c: Color, dark: Color) -> void:
	var cy := h * 0.5 + 0.35
	# 机身：细长条（+Z 是机头）
	body.add_child(_box(Vector3(w * 0.16, h * 0.30, l * 0.92), body_c,
		Vector3(0.0, cy, 0.0)))
	# 机头锥（用小一号的高光盒近似）+ 尾喷口
	body.add_child(_box(Vector3(w * 0.10, h * 0.20, l * 0.16), hi_c,
		Vector3(0.0, cy, l * 0.50)))
	body.add_child(_cyl(h * 0.13, 0.14, dark, Vector3(0.0, cy, -l * 0.48)))
	# 三角主翼：两片后掠楔形，用薄扁盒 + rotation.y 做后掠角近似（不进碰撞）
	for side in [-1.0, 1.0]:
		var wing := _box(Vector3(w * 0.46, 0.09, l * 0.44), body_c,
			Vector3(side * w * 0.30, cy - h * 0.04, -l * 0.02))
		wing.rotation.y = side * deg_to_rad(28.0)
		body.add_child(wing)
		# 翼尖高光条，俯视描出三角轮廓
		var tip := _box(Vector3(w * 0.12, 0.10, l * 0.18), hi_c,
			Vector3(side * w * 0.46, cy - h * 0.04, -l * 0.12))
		tip.rotation.y = side * deg_to_rad(28.0)
		body.add_child(tip)
		# 平尾（机尾两侧小翼）
		body.add_child(_box(Vector3(w * 0.18, 0.08, l * 0.14), lo_c,
			Vector3(side * w * 0.16, cy, -l * 0.40)))
	# 单垂尾
	body.add_child(_box(Vector3(0.10, h * 0.52, l * 0.22), lo_c,
		Vector3(0.0, cy + h * 0.30, -l * 0.38)))
	# 座舱盖（玻璃，供 VehicleFX 裂纹替换）
	var canopy := _box(Vector3(w * 0.13, h * 0.16, l * 0.20), glass_c,
		Vector3(0.0, cy + h * 0.20, l * 0.22))
	v._glass = canopy
	body.add_child(canopy)


## 真模型车体：GLB / FBX 走 PackedScene，关卡导出的 .obj 走 Mesh。
## 两条路都只替换外观 —— 碰撞盒、档位尺寸、座位 / 挂点锚点一律不变
## （v3 结论①的「后补契约」）。加载失败返回 null，调用方继续走占位几何体。
static func _attach_model(v, body: Node3D, path: String) -> Node:
	if path == "" or not ResourceLoader.exists(path):
		return null
	var res: Resource = load(path)
	if res is PackedScene:
		var inst: Node = (res as PackedScene).instantiate()
		if inst == null:
			push_error("[vehicle] 车体模型实例化失败，回退占位几何: %s" % path)
			return null
		body.add_child(inst)
		return inst
	if res is Mesh:
		var mi := MeshInstance3D.new()
		mi.name = "VehicleModel"
		mi.mesh = res as Mesh
		body.add_child(mi)
		_fit_model_to_def(mi, v.def as Dictionary)
		_apply_level_material(mi, path)
		return mi
	push_error("[vehicle] 车体模型类型不支持，回退占位几何: %s" % path)
	return null


## V-47 ｜ 把关卡 .obj 网格按 AABB 归一化到档位表 width / height / length。
## obj 原点与比例都不可信（Unity / AssetStudio 导出），所以三轴独立缩放，
## 让视觉包围盒精确等于碰撞盒（veh_art_check 对真模型档位是 ±5% 硬判）；
## XZ 中心对齐、Y 底面贴地 —— Body 原点就在地面，轮子 / 座位锚点都按这个算。
## ⚠ 不旋转：若模型长轴不在 +Z，会沿 Z 被拉伸，挑模型时按车型校正。
static func _fit_model_to_def(mi: MeshInstance3D, def: Dictionary) -> void:
	var mesh := mi.mesh
	if mesh == null:
		return
	var box: AABB = mesh.get_aabb()
	if box.size.x <= 0.001 or box.size.y <= 0.001 or box.size.z <= 0.001:
		return
	var w := float(def.get("width", 1.8))
	var h := float(def.get("height", 1.3))
	var l := float(def.get("length", 3.2))
	var s := Vector3(w / box.size.x, h / box.size.y, l / box.size.z)
	mi.scale = s
	var c: Vector3 = box.get_center()
	mi.position = Vector3(-c.x * s.x, -box.position.y * s.y, -c.z * s.z)


## AssetStudio 导出的 .obj 不带 mtl，Godot 导入后是白模；按网格名从材质库取回
## 带 albedo / normal 的 StandardMaterial3D。load() 走资源缓存，刷车不会重复解析。
static func _apply_level_material(mi: MeshInstance3D, path: String) -> void:
	var lib := load(LEVEL_MATERIAL_LIB) as LevelMaterialLib
	if lib == null:
		return
	var mat := lib.for_mesh(path)
	if mat != null:
		mi.material_override = mat


## 把提取出来的外部 .material.tres 绑回 GLB 网格。
## ⚠ 导入器（含本工程自定义引擎）只会生成内嵌 StandardMaterial3D，项目统一
##    shader 的材质是同目录的独立资源，GLB 并不引用它们；不做这一步，贴图
##    虽然挂在 albedo_texture 上，却不是 ShaderMaterial，入库检查的
##    「贴图已绑定」断言会静默判 BAD。
## ⚠ .import 的 materials/extract=0 且 .godot 缓存不入库：靠重新导入或改缓存
##    都不可复现，只能在挂树后按网格名显式绑一次。
static func apply_model_materials(inst: Node, def: Dictionary) -> int:
	var mapping := def.get("model_materials", {}) as Dictionary
	if mapping.is_empty():
		return 0
	var applied := 0
	for c in _collect_meshes(inst):
		var mi := c as MeshInstance3D
		if mi == null or mi.mesh == null or not mapping.has(mi.name):
			continue
		var mat := load(str(mapping[mi.name])) as ShaderMaterial
		if mat == null:
			push_error("[vehicle] 外部材质加载失败，保留导入材质: %s" % str(mapping[mi.name]))
			continue
		for s in mi.mesh.get_surface_count():
			mi.mesh.surface_set_material(s, mat)
		applied += 1
	return applied


static func build_collision(v) -> void:
	# BUG.20 ｜ 碰撞盒按节点名去重：重复 spawn / 构建请求不生成第二个 shape。
	var existing := v.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if existing != null and is_instance_valid(existing) and existing.shape != null:
		return
	v.collision_build_count += 1
	var hull := FleetDefs.hull_size(v.def)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = hull
	shape.shape = box
	shape.position = Vector3(0.0, hull.y * 0.5, 0.0)
	shape.name = "CollisionShape3D"
	v.add_child(shape)
	if v.def.get("art_revision","") == "jet_r02":
		JetExterior.append_surfaces(v)


static func _build_heli_asset(v, body: Node3D) -> bool:
	"""实例化直升机 FBX：节点搬到 `Body` 下面，保留 Rotor 的直接子节点身份。

	⚠ 两件事不能破：
	· `vehicle_flight.gd` 找的是 `_body` 的直接子节点（名字以 Rotor 开头）；
	· `apply_wreck()` 递归 `_body` 下所有 MeshInstance3D 刷灰——FBX 实例化通常是
	RootNode → Mesh 两层，所以必须把网格搬平到 `Body` 下面，不能整棵挂上去。
	"""
	if not ResourceLoader.exists(HELI_ASSET):
		return false
	var ok := false
	ok = _mount_heli(v, body, HELI_ASSET, "", 0.0, HELI_LOD_DIST) or ok
	if ResourceLoader.exists(HELI_ASSET_LOD1):
		_mount_heli(v, body, HELI_ASSET_LOD1, "_LOD1", HELI_LOD_DIST, 0.0)
	return ok


static func _mount_heli(v, body: Node3D, path: String, suffix: String,
		range_begin: float, range_end: float) -> bool:
	var scene := load(path) as PackedScene
	if scene == null:
		return false
	var inst := scene.instantiate()
	if inst == null:
		return false
	v.add_child(inst)  # 先进树，reparent 才能带上正确的全局变换
	# BUG.37：正式 FBX 的机头朝 -Z，业务 yaw 用 +Z 表示机头方向。把资产
	# 在外观层转 180°，模型前向就跟 `_heading` 一致；载具根节点仍只由
	# 权威 yaw 写，单机 / 联机 / 座位锚点 / 炮口共用这一套角度约定。
	inst.rotation.y = PI
	var mounted: Array = []
	for mi in _collect_meshes(inst):
		if mi == null or mi.mesh == null:
			continue
		mi.reparent(body, true)
		mounted.append(mi)
	if mounted.is_empty():
		inst.queue_free()
		return false
	# ⚠ 旋翼不按名字认：Blender 导 FBX 时重名对象的名字会丢（实测 LOD1 的旋翼
	#   节点名变成 `@MeshInstance3D@10`）。按几何认最稳——旋翼是整架飞机最高的那块。
	var rotor: MeshInstance3D = null
	var top_y := -INF
	for mi in mounted:
		var y := _aabb_min_y(mi)
		if y > top_y:
			top_y = y
			rotor = mi
	for mi in mounted:
		if mi == rotor:
			# 桨盘中心不在载具原点上（桅杆在机身中后段），直接转网格会摆；
			# 套一层轴心节点，让它成为 `_body` 的直接子节点 `Rotor`。
			var pivot := _rotor_pivot(body, mi)
			pivot.name = "Rotor" + suffix
			mi.name = "RotorMesh" + suffix
		else:
			mi.name = "HeliBody" + suffix
		if range_end > 0.0:
			mi.visibility_range_end = range_end
		if range_begin > 0.0:
			mi.visibility_range_begin = range_begin
	inst.queue_free()
	return true


static func _aabb_min_y(mi: MeshInstance3D) -> float:
	var local := mi.mesh.get_aabb()
	var t: Transform3D = mi.global_transform
	var lo := INF
	for corner in [
		Vector3(local.position.x, local.position.y, local.position.z),
		Vector3(local.end.x, local.position.y, local.position.z),
		Vector3(local.position.x, local.position.y, local.end.z),
		Vector3(local.end.x, local.position.y, local.end.z),
	]:
		lo = minf(lo, (t * corner).y)
	return lo


static func _rotor_pivot(body: Node3D, rotor: MeshInstance3D) -> Node3D:
	var center_world := rotor.global_transform * rotor.mesh.get_aabb().get_center()
	var center_body := body.global_transform.affine_inverse() * center_world
	var pivot := Node3D.new()
	pivot.transform = Transform3D(Basis.IDENTITY, Vector3(center_body.x, 0.0, center_body.z))
	body.add_child(pivot)
	rotor.reparent(pivot, true)
	return pivot


static func _collect_meshes(node: Node) -> Array:
	var out: Array = []
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		out.append_array(_collect_meshes(c))
	return out


## 残骸外观：整个车身刷成焦灰、歪一点、塌一点（损毁时由 `VehicleDamage` 经车身转发调用）
static func apply_wreck(v) -> void:
	if v._wreck_applied or v._body == null:
		return
	v._wreck_applied = true
	var wreck := Color(0.35, 0.35, 0.37)
	# ⚠ 必须递归，且 owned 必须传 false。两个坑，踩了都是"静默失效"：
	#   · get_children() 只扫顶层 —— 真模型（fbx/gltf 实例化后通常是
	#     RootNode → Mesh 两层）整块漏刷，车毁了还是原来的颜色，且不报错；
	#   · find_children() 的 owned 默认 true，而运行期 add_child 出来的节点
	#     没有 owner，会一个都找不到（同 vehicle_turret_visual.gd:104 那个坑）。
	var body: Node3D = v._body
	# 用整台车找网格：真模型炮塔挂在 Muzzle 下，不在 Body 子树里；残骸必须
	# 连炮塔一起刷焦，否则车毁了车顶还是新漆。
	for c in v.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi == null:
			continue
		var m := StandardMaterial3D.new()
		m.albedo_color = wreck
		m.roughness = 0.95
		mi.material_override = m
	body.rotation.z = 0.10
	body.position.y -= 0.12
	if v._muzzle != null and is_instance_valid(v._muzzle):
		v._muzzle.rotation.z = 0.10
		v._muzzle.position.y -= 0.12
