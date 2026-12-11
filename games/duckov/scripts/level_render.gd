extends Node3D
class_name LevelRender
## MultiMesh 渲染层：Godot 4.7 不序列化 MultiMesh 的实例变换，所以变换数据随
## 场景保存为扁平数组，节点进入树时再回填到各个 MultiMesh 上。
## 由 tools/bake_level.gd 生成。

## Material library: the AssetStudio obj export carries no mtl, so every mesh
## lands in Godot untextured. The real mesh -> material -> texture chain only
## exists inside the Unity assets; tools/_unity_mat_dump.py pulls it out and
## tools/_level_mat_build.py turns it into this library, keyed by mesh name.
## 默认材质库：拼接世界里两张图（level34 desert + level10 farm）的网格都在这份
## world_materials.tres 里（1538/1538 全覆盖），单图那份只有 level34 的 1108 个。
const MATERIAL_LIB := "res://games/duckov/art/level/materials/world_materials.tres"
## MAP.0 / M-01：烘焙时按 LevelConfig.material_lib 写进产物，新图自带材质库，
## 不用改这个常量。留空（历史产物）就退回上面的 level34 那份。
@export var material_lib := ""

@export var group_names: PackedStringArray = PackedStringArray()
@export var group_counts: PackedInt32Array = PackedInt32Array()
@export var instance_transforms: PackedFloat32Array = PackedFloat32Array()
@export var group_aabbs: PackedFloat32Array = PackedFloat32Array()

var _applied := false
var _lib: LevelMaterialLib = null
var _lib_checked := false
var _apply_attempts := 0


func _ready() -> void:
	apply_instance_data()


## 实例变换数据是不是真的落到各个 MultiMesh 上了。
##
## LevelOcclusion 建表前会来问一次：拿空变换（全部堆在原点的那一坨）建出来的
## 网格表会让每条规则都判错，成片实例被划进"该淡出"，表现就是走近建筑时整栋
## 楼凭空消失。正常情况下 _ready 里就回填完了，这里只是给"数据晚到"兜个底。
func instance_data_ready() -> bool:
	if _applied and _verify_instance_data():
		return true
	if instance_transforms.is_empty() or group_names.is_empty():
		return false
	if _apply_attempts >= 3:
		if not _verify_instance_data():
			push_warning("[level_render] 实例变换回填校验不过，遮挡网格表可能不准")
		return _applied
	_apply_attempts += 1
	apply_instance_data()
	return _applied and _verify_instance_data()


## 抽查组 0 的第 0 个实例：它的位置要和变换数组里写的一致。
func _verify_instance_data() -> bool:
	if not _applied:
		return false
	if instance_transforms.size() < 12:
		return false
	var mmi := get_node_or_null(group_names[0]) as MultiMeshInstance3D
	if mmi == null or mmi.multimesh == null or mmi.multimesh.instance_count == 0:
		return false
	var want := Vector3(instance_transforms[9], instance_transforms[10], instance_transforms[11])
	return mmi.multimesh.get_instance_transform(0).origin.is_equal_approx(want)


func apply_instance_data() -> void:
	if _applied or instance_transforms.is_empty():
		return
	_applied = true
	var cursor := 0
	for i in range(group_names.size()):
		var mmi := get_node_or_null(group_names[i]) as MultiMeshInstance3D
		var count: int = group_counts[i]
		if mmi == null or mmi.multimesh == null:
			cursor += count * 12
			continue
		var mm := mmi.multimesh
		for j in range(count):
			mm.set_instance_transform(j, _read_transform(cursor))
			cursor += 12
		mm.custom_aabb = _read_aabb(i)
		_apply_material(mmi)


## BUG.35：破坏是终态。把命中的可视实例永久置为零缩放，并同步改写
## `instance_transforms` 源数据与 LevelOcclusion 的 `_orig` 缓存。
## 旧逻辑只把实例挪到地下（可逆隐藏）：遮挡淡入结束会拿缓存把原模型写回，
## 玩家走远就看到"模型复活但没碰撞体"，靠近又会留下半透明幽灵副本。
## 仅在破墙时扫描，常规帧不增加任何开销。
func destroy_instance_near(world_center: Vector3, tolerance: float) -> Dictionary:
	apply_instance_data()
	# 移除所有"与破口点重合"的终态实例：同一碰撞体可能由多个材质 / 网格
	# 分组拼接，只改一个会留下半截模型。
	var destroyed: Array[Dictionary] = []
	var removed: Array[Dictionary] = []
	var occ := _find_occlusion()
	# 先按"包住破口点"匹配：MultiMesh 实例的原点常常在墙根/角上，
	# 只比 AABB 中心距离会漏掉（大墙中心离破口十几米），拆了墙画面却不动。
	var local_point := global_transform.affine_inverse() * world_center
	for gi in range(group_names.size()):
		var name0 := group_names[gi]
		var mmi0 := get_node_or_null(name0) as MultiMeshInstance3D
		if mmi0 == null or mmi0.multimesh == null or mmi0.multimesh.mesh == null:
			continue
		var mm0 := mmi0.multimesh
		var box := mm0.mesh.get_aabb().grow(0.75)
		for i in mm0.instance_count:
			# BUG.35：用权威源变换匹配，不能用 live 变换。墙被遮挡淡出时
			# live 实例已被缩放置零（basis≈0），用 live 匹配会把它当成"已移除"
			# 跳过，破坏终态没写进源数据 / 遮挡缓存，restore_all 就会拿旧
			# _orig 把完整模型写回来（靠近虚影、离开复现）。源变换只被破坏
			# 改写、不受遮挡淡出影响，所以才能稳定定位当前正被淡出的墙。
			var xf := _source_transform(gi, i)
			if xf.basis.x.length() < 0.0001:
				continue
			var inside := xf.affine_inverse() * local_point
			if not box.has_point(inside):
				continue
			var res0 := _destroy_instance(gi, mmi0, mm0, i, xf)
			_sync_occlusion(occ, mmi0, i, res0)
			destroyed.append(res0)
			removed.append({"group": str(mmi0.name), "index": i,
				"origin": xf.origin, "source_at": _transform_offset(gi, i)})
	if not destroyed.is_empty():
		var first: Dictionary = destroyed[0]
		first["removed"] = removed
		return first
	# 破口点没落在任何实例盒里时，退回容差内的最近实例。
	var best_distance := tolerance
	var best_gi := -1
	var best_mmi: MultiMeshInstance3D = null
	var best_mm: MultiMesh = null
	var best_index := -1
	var best_xf := Transform3D.IDENTITY
	for gi in range(group_names.size()):
		var name1 := group_names[gi]
		var mmi := get_node_or_null(name1) as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var mm := mmi.multimesh
		var local_center := mm.mesh.get_aabb().get_center()
		for i in mm.instance_count:
			var xf := _source_transform(gi, i)
			if xf.basis.x.length() < 0.0001:
				continue
			var center := global_transform * (xf * local_center)
			var distance := center.distance_to(world_center)
			if distance < best_distance:
				best_distance = distance
				best_gi = gi
				best_mmi = mmi
				best_mm = mm
				best_index = i
				best_xf = xf
	if best_mm == null or best_mmi == null:
		return {}
	var last := _destroy_instance(best_gi, best_mmi, best_mm, best_index, best_xf)
	_sync_occlusion(occ, best_mmi, best_index, last)
	last["removed"] = [{"group": str(best_mmi.name), "index": best_index,
		"origin": best_xf.origin, "source_at": _transform_offset(best_gi, best_index)}]
	return last


func _sync_occlusion(occ: Node, mmi: MultiMeshInstance3D, idx: int,
		_res: Dictionary) -> void:
	if occ == null or not occ.has_method("destroy_instance"):
		return
	if mmi == null or mmi.multimesh == null:
		return
	var zero := mmi.multimesh.get_instance_transform(idx)
	occ.call("destroy_instance", mmi.multimesh, idx, zero)


func _destroy_instance(gi: int, mmi: MultiMeshInstance3D, mm: MultiMesh,
		idx: int, xf: Transform3D) -> Dictionary:
	# 零基 + 保留原点：退化成点，不画像素也不投影阴影；与 LevelOcclusion
	# 的隐藏变换形状一致，避免两套缓存互相把对方写回。
	var zero := Transform3D(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, xf.origin)
	mm.set_instance_transform(idx, zero)
	# 源数据也改成终态：新进程加载 / 再次 apply_instance_data 不会拿旧变换覆盖。
	var at := _transform_offset(gi, idx)
	if at >= 0 and at + 11 < instance_transforms.size():
		for k in range(9):
			instance_transforms[at + k] = 0.0
		instance_transforms[at + 9] = xf.origin.x
		instance_transforms[at + 10] = xf.origin.y
		instance_transforms[at + 11] = xf.origin.z
	# 遮挡系统缓存了原始变换，淡入结束会写回；同步改成终态并清幽灵副本。
	var occ := _find_occlusion()
	if occ != null and occ.has_method("destroy_instance"):
		occ.call("destroy_instance", mm, idx, zero)
	# 遮挡系统的 force_build / 后建索引会消费 pending；这里再读一次真实终态，
	# 避免测试夹具或重载后的节点把旧 Transform 写回来。
	mm.set_instance_transform(idx, zero)
	return {"group": str(mmi.name), "index": idx, "origin": xf.origin,
		"source_at": at}


func _find_occlusion() -> Node:
	var p := get_parent()
	if p == null:
		return null
	var occ := p.get_node_or_null("LevelOcclusion")
	if occ != null:
		return occ
	for c in p.get_children():
		if c is LevelOcclusion:
			return c
	return null


func _transform_offset(gi: int, idx: int) -> int:
	if gi < 0 or gi >= group_counts.size():
		return -1
	var at := 0
	for g in range(gi):
		at += int(group_counts[g]) * 12
	return at + idx * 12


## 破坏匹配用的权威变换：`instance_transforms` 源数据（烘焙写入、破坏时改终态）。
## 它是"这个实例原本摆在哪"的唯一真值，遮挡淡出只改 live MultiMesh、不改它。
## 源数据不可用（运行时生成的渲染层）时退回 live 变换，保证老路径仍可定位。
func _source_transform(gi: int, idx: int) -> Transform3D:
	var at := _transform_offset(gi, idx)
	if at >= 0 and at + 11 < instance_transforms.size():
		return _read_transform(at)
	if gi >= 0 and gi < group_names.size():
		var mmi := get_node_or_null(group_names[gi]) as MultiMeshInstance3D
		if mmi != null and mmi.multimesh != null and idx < mmi.multimesh.instance_count:
			return mmi.multimesh.get_instance_transform(idx)
	return Transform3D.IDENTITY


## 兼容旧调用名；现在破坏是终态，不再是可逆的距离隐藏。
func hide_instance_near(world_center: Vector3, tolerance: float) -> bool:
	return not destroy_instance_near(world_center, tolerance).is_empty()


func _apply_material(mmi: MultiMeshInstance3D) -> void:
	var mesh: Mesh = mmi.multimesh.mesh
	if mesh == null:
		return
	if not _lib_checked:
		_lib_checked = true
		_lib = _load_material_lib()
	if _lib == null:
		return
	# 烘出来的一面墙若被开过门洞，网格是运行时生成的（没有 resource_path），
	# 材质键由烘焙工具写在 mat_key 里
	var key := mesh.resource_path
	if mesh.has_meta("mat_key"):
		key = mesh.get_meta("mat_key") as String
	var mat := _lib.for_mesh(key)
	if mat != null:
		mmi.material_override = mat


## 读材质库。量产中途的新图（几何先出、材质后补）本来就没有库，`load()` 一个不
## 存在的资源会每组刷一次 ERROR 还把进程退出码顶成 1——换 id 跑图就这样被判失败。
## 库不存在是**正常状态**，只提示一次、按无材质渲染，不再刷屏也不改退出码。
func _load_material_lib() -> LevelMaterialLib:
	var path := MATERIAL_LIB
	if material_lib != "":
		path = material_lib
	if not ResourceLoader.exists(path):
		push_warning("[level_render] 材质库不存在，本图按无材质渲染：%s" % path)
		return null
	return load(path) as LevelMaterialLib


func _read_transform(at: int) -> Transform3D:
	var f := instance_transforms
	return Transform3D(
		Vector3(f[at], f[at + 1], f[at + 2]),
		Vector3(f[at + 3], f[at + 4], f[at + 5]),
		Vector3(f[at + 6], f[at + 7], f[at + 8]),
		Vector3(f[at + 9], f[at + 10], f[at + 11]))


func _read_aabb(group_index: int) -> AABB:
	var at := group_index * 6
	var f := group_aabbs
	if f.size() < at + 6:
		return AABB()
	return AABB(Vector3(f[at], f[at + 1], f[at + 2]), Vector3(f[at + 3], f[at + 4], f[at + 5]))
