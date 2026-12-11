extends Node3D
class_name WorldItem
## 地上的一坨东西：走过去按 E 捡起来。
##
## 鸭科夫里地上的战利品是一个"容器"（LootBox），走近打开一个小格子界面；
## 这里简化成"一坨 = 一个物品堆"，走近按 E 直接进背包，捡不完的留在地上。

const GROUP := "world_items"
const AttachmentExterior := preload("res://games/duckov/scripts/attachment_exterior.gd")
const ItemDef := preload("res://games/duckov/scripts/item_data.gd")
const PICKUP_RANGE := 2.4
const BOB_SPEED := 2.2
const SPIN_SPEED := 0.8

var stack: ItemStack = null
var _age := 0.0
var _base_y := 0.0


## 在地上生成一堆东西。
static func spawn(item_stack: ItemStack, at: Vector3) -> WorldItem:
	if item_stack == null or item_stack.is_empty():
		return null
	var wi := WorldItem.new()
	var tree := Engine.get_main_loop() as SceneTree
	# BUG-245 D｜挂到 current_scene（与 combat_fx.gd:514 一致），不再用
	# root.get_child(count-1)：那可能命中运行时 CanvasLayer（net_team_pick），
	# 掉落物会不可见或随该层一起销毁。
	var parent: Node = null if tree == null else tree.current_scene
	# 兜底：current_scene 缺失 / 非 Node3D 时退到 root 下第一个 Node3D，
	# 再不行挂 root，保证 WorldItem 始终在 3D 世界父链下、global_position 语义不变。
	if not (parent is Node3D) and tree != null:
		parent = null
		for c in tree.root.get_children():
			if c is Node3D:
				parent = c as Node3D
				break
		if parent == null:
			parent = tree.root
	if parent == null:
		wi.free()
		return null
	parent.add_child(wi)
	wi.global_position = at
	wi.setup(item_stack)
	return wi


func setup(item_stack: ItemStack) -> void:
	stack = item_stack
	add_to_group(GROUP)
	_build_mesh()
	_base_y = global_position.y
	# 落地的东西稍微散开一点，别叠在一起
	rotation.y = randf() * TAU


func _build_mesh() -> void:
	if stack == null or stack.data == null:
		return
	var d := stack.data
	var s := 0.34 * d.drop_scale
	var exterior: Mesh = null
	if d.attachment != null:
		exterior = AttachmentExterior.display_mesh(d.attachment, "", true)
	if exterior != null:
		var mi := MeshInstance3D.new()
		mi.name = "AttachmentExterior"
		mi.mesh = exterior
		var bounds := exterior.get_aabb()
		var k := s * 1.65 / maxf(0.001, bounds.size[bounds.size.max_axis_index()])
		mi.scale = Vector3.ONE * k
		var center := bounds.get_center()
		# 漂浮最低点为 -0.10；把旋转中心留在原拾取坐标，无需改拾取距离。
		mi.position = Vector3(-center.x * k, 0.11 - bounds.position.y * k, -center.z * k)
		add_child(mi)
		if d.quality >= ItemDefs.Quality.RARE:
			_add_quality_ring(d, s)
		return
	_add_category_box(d, s)
	if d.quality >= ItemDefs.Quality.RARE:
		_add_quality_halo(d, s * 0.5)


func _add_quality_ring(d: ItemDef, s: float) -> void:
	# 留出可辨认的物品剪影；品质色显示在脚下，不覆盖原材质。
	var ring := TorusMesh.new()
	ring.inner_radius = s * 0.84
	ring.outer_radius = s * 0.91
	ring.rings = 32
	ring.ring_segments = 6
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(d.quality_color(), 0.78)
	var node := MeshInstance3D.new()
	node.name = "RarityRing"
	node.mesh = ring
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.position.y = 0.11
	add_child(node)


func _add_category_box(d: ItemDef, s: float) -> void:
	var box := BoxMesh.new()
	match d.category:
		ItemDefs.Category.BULLET:
			box.size = Vector3(s * 0.7, s * 0.9, s * 0.7)
		ItemDefs.Category.WEAPON:
			box.size = Vector3(s * 0.5, s * 0.5, s * 2.4)
		ItemDefs.Category.BACKPACK, ItemDefs.Category.CONTAINER:
			box.size = Vector3(s * 1.3, s * 1.4, s * 1.0)
		_:
			box.size = Vector3(s, s, s)
	var mi := MeshInstance3D.new()
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = d.category_color()
	mat.metallic = 0.15
	mat.roughness = 0.7
	mat.emission_enabled = true
	mat.emission = d.quality_color()
	mat.emission_energy = 0.25
	mi.material_override = mat
	# BUG-245｜box 底部不低于地面：mesh 抬到半高 s*0.5，核心不再陷进地里。
	# 只改视觉高度，WorldItem.global_position 语义不变，nearest() 3D 距离判定不变。
	mi.position.y = s * 0.5
	add_child(mi)


func _add_quality_halo(d: ItemDef, lift: float) -> void:
	var halo := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.3
	sphere.height = 0.6
	sphere.radial_segments = 8
	sphere.rings = 4
	halo.mesh = sphere
	var hm := StandardMaterial3D.new()
	hm.albedo_color = d.quality_color()
	hm.emission_enabled = true
	hm.emission = d.quality_color()
	hm.emission_energy = 1.2
	hm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if d.id == "energy_core":
		# BUG-245｜核心抬高、正面普通 alpha 混合，避免被地面深度裁成半圆。
		hm.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
		hm.cull_mode = BaseMaterial3D.CULL_BACK
		hm.no_depth_test = true
	else:
		hm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		hm.cull_mode = BaseMaterial3D.CULL_DISABLED
	halo.material_override = hm
	halo.scale = Vector3.ONE * 0.9
	halo.position.y = lift
	add_child(halo)


func _process(delta: float) -> void:
	_age += delta
	position.y = _base_y + sin(_age * BOB_SPEED) * 0.05 - 0.05
	rotation.y += delta * SPIN_SPEED


## 被捡走 n 个；返回实际捡走的数量，捡空了就自己消失。
func take(amount: int) -> int:
	if stack == null or stack.is_empty():
		return 0
	var got := stack.take_amount(amount)
	if stack.is_empty():
		queue_free()
	return got


func label() -> String:
	if stack == null or stack.data == null:
		return ""
	return "%s x%d" % [stack.data.display_name, stack.count]


## 找离某个点最近的一坨（在拾取范围内）。
static func nearest(from: Vector3, max_range := PICKUP_RANGE) -> WorldItem:
	var best: WorldItem = null
	var best_d := max_range
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var wi := n as WorldItem
		if wi == null or wi.stack == null or wi.stack.is_empty():
			continue
		var d := wi.global_position.distance_to(from)
		if d < best_d:
			best_d = d
			best = wi
	return best
