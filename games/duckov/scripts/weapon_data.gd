class_name WeaponData
extends Resource
## 一把枪的定义：类别、口径、槽位、开火模式、基础属性、外观挂点。
##
## 真正的"数值"全在 `base_stats`（WeaponStats）里，配件和弹种再往上叠加成，
## 由 `GunBuild.resolve()` 算出最终数值。这样一把枪在仓库里是"空枪"，
## 装什么配件 / 压什么弹，就是两个独立维度。

@export_group("身份")
@export var id := ""
@export var display_name := "Gun"
@export var description := ""
@export var weapon_type: WeaponDefs.GunType = WeaponDefs.GunType.AR
## 武器专属标签，用来接"XX 专用"配件（鸭科夫的 Tag_Acc_Mosin 之类）
@export var gun_tag := ""
## 模块化平台（ar15 / ak）；空 = 旧平铺枪。
@export var platform_id := ""

@export_group("弹药")
@export var caliber: CaliberData = null
## 默认压什么弹；留空就从同口径里挑普通弹
@export var default_ammo: AmmoData = null
## 备弹（换弹池），每个弹种分开记
@export var reserve_ammo := 150
## 限制只能用这些弹；留空 = 同口径全都能用
@export var ammo_whitelist: Array[AmmoData] = []

@export_group("开火")
## 可用的开火模式；留空就按武器类别取默认
@export var fire_modes: Array[int] = []
## 默认开火模式
@export var default_fire_mode: WeaponDefs.FireMode = WeaponDefs.FireMode.AUTO
## 打出什么弹丸；留空按类别取默认
@export var projectile_kind: WeaponDefs.ProjectileKind = -1

@export_group("槽位")
## 这把枪有哪些槽位；留空就按武器类别取默认
@export var slots: Array[int] = []
## 出厂自带什么配件
@export var stock_attachments: Array[AttachmentData] = []
## 模块化装配树；非空时武器按节点装配，weapon_mesh 只画机匣本体。
@export var assembly_profile: AssemblyProfile = null

@export_group("属性")
@export var base_stats: WeaponStats = null

@export_group("外观")
## Optional packaged character art for the workbench; available in exported games as well.
@export var workbench_visual: Resource
## A native scene with clip tracks for the shared Traveler skeleton. Loaded on equip.
@export_file("*.scn") var field_motion_asset := ""
## Optional Traveler mesh for this clip. Same geometry, skeleton and surface layout; only skin weights differ.
@export_file("*.res") var field_actor_skin := ""
## Optional rest body with its stock magazine removed, for a separately fitted magazine.
@export var field_without_mag: Mesh
## Warducks character props. The item ledger still belongs to GunBuild.
@export var reload_prop: Mesh
@export var reload_prop_center := Vector3.ZERO
@export var loose_shell_reload := false
## An explicitly empty set is distinct from the legacy category default.
@export var fixed_configuration := false
## Optional game compatibility policy applied by the inventory authority to the proposed build.
@export var reference_policy := ""
## 独立外观场景可包含可动网格和美术标记，基础 Mesh 仍供兼容视图使用。
@export var field_visual: PackedScene
@export var weapon_mesh: Mesh = null
@export var mesh_position := Vector3.ZERO
@export var mesh_rotation_degrees := Vector3.ZERO
@export var mesh_scale := 1.0
## 与改装槽无关的固定基础件（例如 M4 的缓冲管）。世界模型和改枪台
## 预览都渲染它，保证空枪尾部完整；它不参与槽位、背包和属性结算。
@export var base_detail_mesh: Mesh = null
@export var base_detail_transform := Transform3D.IDENTITY
@export var muzzle_offset := Vector3(0.0, 0.1, 0.4)
@export var socket_muzzle := Vector3(0.0, 0.0, 0.42)
@export var socket_grip := Vector3(0.0, -0.09, 0.02)
@export var socket_scope := Vector3(0.0, 0.085, 0.12)
@export var socket_stock := Vector3(0.0, 0.0, -0.22)
@export var socket_magazine := Vector3(0.0, -0.13, 0.10)
@export var socket_tactical := Vector3(0.05, -0.04, 0.22)
@export var socket_special := Vector3(-0.06, 0.02, 0.06)
@export var socket_scale := 1.0
## 没有逐枪指定枪口挂点时，按网格最前端的枪口圆环自动定位。
## B 键改枪台和世界内持枪模型共用这里，避免配件悬在枪管下方。
@export var auto_muzzle_socket := true

var _muzzle_socket_cache := Vector3.INF
var _muzzle_socket_key := ""


# ---------------------------------------------------------------- 派生数据

func type_name() -> String:
	return WeaponDefs.gun_type_name(weapon_type)


func is_modular() -> bool:
	return assembly_profile != null or platform_id != ""


## 优先用资源里手配的装配树；否则按平台从 AssemblyLibrary 取代码定义的树。
func get_assembly_profile() -> AssemblyProfile:
	if assembly_profile != null:
		return assembly_profile
	if platform_id == "":
		return null
	# 同平台的枪共用接口规则，但出厂件按枪区分（M16 是 20 寸管，AK74U 是短管）。
	return AssemblyLibrary.profile_for(platform_id, id)


func platform_name() -> String:
	match platform_id:
		"ar15":
			return "AR-15"
		"ak":
			return "AK"
	return platform_id


func caliber_name() -> String:
	return caliber.short_name if caliber != null else "?"


## 这把枪有哪些槽位（没配就按类别给默认）。
func get_slots() -> Array[int]:
	if fixed_configuration:
		return []
	if not slots.is_empty():
		return slots
	return WeaponDefs.default_slots(weapon_type)


func has_slot(slot: int) -> bool:
	for s in get_slots():
		if int(s) == slot:
			return true
	return false


func get_fire_modes() -> Array[int]:
	if not fire_modes.is_empty():
		return fire_modes
	return WeaponDefs.default_fire_modes(weapon_type)


func get_projectile_kind() -> int:
	return WeaponDefs.default_projectile(weapon_type) if projectile_kind < 0 else int(projectile_kind)


func get_socket(slot: int) -> Transform3D:
	var p := Vector3.ZERO
	match slot:
		WeaponDefs.SlotType.MUZZLE, WeaponDefs.SlotType.MUZZLE_LINK:
			p = _muzzle_socket()
		WeaponDefs.SlotType.GRIP:
			p = socket_grip
		WeaponDefs.SlotType.SCOPE:
			p = socket_scope
		WeaponDefs.SlotType.STOCK:
			p = socket_stock
		WeaponDefs.SlotType.MAGAZINE:
			p = socket_magazine
		WeaponDefs.SlotType.TACTICAL:
			p = socket_tactical
		WeaponDefs.SlotType.SPECIAL:
			p = socket_special
	return Transform3D(Basis().scaled(Vector3.ONE * socket_scale), p)


## 枪口挂点优先认逐枪指定值；仍用通用默认值时，从自身网格最前端的
## 圆环求中心。近战/弓弩等前端不是枪口的模型会退回 muzzle_offset。
func _muzzle_socket() -> Vector3:
	if not auto_muzzle_socket or not socket_muzzle.is_equal_approx(
			WeaponDefs.default_socket(WeaponDefs.SlotType.MUZZLE)):
		return socket_muzzle
	if weapon_mesh == null:
		return muzzle_offset
	var key := "%s|%s|%s|%.6f" % [str(weapon_mesh.get_instance_id()),
		mesh_position, mesh_rotation_degrees, mesh_scale]
	if key == _muzzle_socket_key and _muzzle_socket_cache.is_finite():
		return _muzzle_socket_cache
	_muzzle_socket_key = key
	_muzzle_socket_cache = muzzle_offset
	var mesh_xf := Transform3D(
		Basis.from_euler(Vector3(
			deg_to_rad(mesh_rotation_degrees.x),
			deg_to_rad(mesh_rotation_degrees.y),
			deg_to_rad(mesh_rotation_degrees.z))).scaled(Vector3.ONE * mesh_scale),
		mesh_position)
	var points := PackedVector3Array()
	var front_z := -INF
	var rear_z := INF
	for surface in weapon_mesh.get_surface_count():
		var arrays := weapon_mesh.surface_get_arrays(surface)
		if arrays.size() <= Mesh.ARRAY_VERTEX:
			continue
		var verts := arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
		if verts == null:
			continue
		for raw in verts:
			var v := mesh_xf * raw
			points.append(v)
			front_z = maxf(front_z, v.z)
			rear_z = minf(rear_z, v.z)
	# 用模型自身长度判断“前端”是否可信：短枪（ADAR 仅 11 cm）也能定位，
	# 而弓弩/近战那种前端只是小凸起的网格会被挡住。
	if not is_finite(front_z) or not is_finite(rear_z) \
			or front_z < 0.02 or front_z - rear_z < 0.05 or front_z > 2.0:
		return _muzzle_socket_cache
	var tolerance := 0.006 * maxf(mesh_scale, 0.0001)
	var min_x := INF
	var max_x := -INF
	var min_y := INF
	var max_y := -INF
	var ring_count := 0
	for v in points:
		if front_z - v.z > tolerance:
			continue
		ring_count += 1
		min_x = minf(min_x, v.x)
		max_x = maxf(max_x, v.x)
		min_y = minf(min_y, v.y)
		max_y = maxf(max_y, v.y)
	var center_x := (min_x + max_x) * 0.5
	var center_y := (min_y + max_y) * 0.5
	var span := maxf(max_x - min_x, max_y - min_y)
	if ring_count < 3 or span > 0.25 or absf(center_x) > 0.2:
		return _muzzle_socket_cache
	_muzzle_socket_cache = Vector3(center_x, center_y, front_z)
	return _muzzle_socket_cache


func get_base_stats() -> WeaponStats:
	if base_stats != null:
		return base_stats
	base_stats = WeaponStats.new()
	return base_stats


## 手枪 / 冲锋枪这类"单手"武器，持枪姿势和步枪不一样。
func is_one_handed() -> bool:
	return weapon_type == WeaponDefs.GunType.PISTOL or weapon_type == WeaponDefs.GunType.MAGNUM \
		or weapon_type == WeaponDefs.GunType.THROWABLE


func is_melee() -> bool:
	return weapon_type == WeaponDefs.GunType.MELEE


## 该弹种能不能装进这把枪。
func accepts_ammo(ammo: AmmoData) -> bool:
	if ammo == null or caliber == null:
		return false
	if ammo.caliber == null or ammo.caliber.resource_path != caliber.resource_path:
		return false
	if ammo_whitelist.is_empty():
		return true
	for a in ammo_whitelist:
		if a != null and a.resource_path == ammo.resource_path:
			return true
	return false
