class_name BreachWall
extends RefCounted
## 将 MAP.0 的可破坏木板/金属板标记接到已烘焙的独立碰撞体。
## 标记尚欠 HP 的旧图按材质家族给运行时默认值，避免整图 139 个候选都变成无敌墙。

const MARKER_FILES := [
	"res://games/duckov/data/levels/level34_markers.tres",
	"res://games/duckov/data/levels/level10_markers.tres",
]
## 本进程装过的可破坏墙体。掉出 breachable_wall 组的已破坏件也要在这里，
## 新客户端进场时才能收到"这面墙已经没了"的快照。
static var _known: Array[StaticBody3D] = []
## BUG.35：进场快照可能早于 LevelRender / LevelOcclusion 建好索引。
## 先记下权威终态，等渲染层就绪再补一次，保证晚加入 / 重连不会复活模型。
static var _pending_broken: Dictionary = {}

## 关卡里没进标记表的建筑件：按网格名兜底成可破坏。
## 规则反过来：**除地形外全部可破坏**——罐体、管道、棚板、车、栏杆、太阳能板、
## 楼梯都算；只有山体 / 岩石 / 挡土墙 / 铁轨 / 地面这些"打不掉的地形"排除，
## 否则玩家能把整张地图的山打没。
const AUTO_WALL := 320.0
const AUTO_BOARD := 90.0
const AUTO_ROADBLOCK := 160.0
const AUTO_CONTAINER := 360.0


static func install(level: Node3D, render: LevelRender) -> int:
	if level == null:
		return 0
	var by_name := {}
	for path in MARKER_FILES:
		if not ResourceLoader.exists(path):
			continue
		var marker_lib := load(path) as Resource
		if marker_lib == null:
			continue
		for raw in marker_lib.get("entries") as Array:
			var entry := raw as Dictionary
			if str(entry.get("type", "")) != "destructible":
				continue
			var family := str(entry.get("family", ""))
			if _default_hp(family) <= 0.0:
				continue
			var tool := str(entry.get("breach_tool", ""))
			if tool != "" and tool != "explosive":
				continue
			var name := str(entry.get("source_name", ""))
			if name != "":
				by_name[name] = entry
	var count := 0
	var auto_count := 0
	# 遮挡层是全场景唯一的，查一次就够。早期版本在每面墙的分支里都查一遍，
	# 1.5 万面墙 × 整棵场景树的 find_children() 会把主线程锁死到"无响应"。
	var occlusion := _find_occlusion(level)
	var pending: Array[Node] = [level]
	while not pending.is_empty():
		var node := pending.pop_back() as Node
		if node is StaticBody3D and node.has_meta(&"src_mesh"):
			var entry := by_name.get(str(node.get_meta(&"src_mesh")), {}) as Dictionary
			if not entry.is_empty():
				var body := node as StaticBody3D
				var hp := _float_or(entry.get("hp", ""),
					_default_hp(str(entry.get("family", ""))))
				var center := Vector3(float(entry.get("pos_x", "0")),
					float(entry.get("pos_y", "0")), float(entry.get("pos_z", "0")))
				body.set_meta(&"breach_hp", hp)
				body.set_meta(&"breach_max_hp", hp)
				body.set_meta(&"breach_center", center)
				body.set_meta(&"breach_id", str(entry.get("marker_id", "")))
				body.set_meta(&"breach_render", render)
				body.set_meta(&"breach_occlusion", occlusion)
				var wall_family := str(entry.get("family", ""))
				body.set_meta(&"breach_surface",
					"metal" if wall_family.to_lower().contains("metal") else "wood")
				body.add_to_group("breachable_wall")
				_known.append(body)
				count += 1
			else:
				var body2 := node as StaticBody3D
				if not body2.has_meta(&"breach_hp"):
					var auto := _auto_profile(str(body2.get_meta(&"src_mesh", "")))
					if not auto.is_empty():
						body2.set_meta(&"breach_hp", float(auto["hp"]))
						body2.set_meta(&"breach_max_hp", float(auto["hp"]))
						body2.set_meta(&"breach_center", body2.global_position)
						body2.set_meta(&"breach_id", "auto:" + str(level.get_path_to(body2)))
						body2.set_meta(&"breach_render", render)
						body2.set_meta(&"breach_occlusion", occlusion)
						body2.set_meta(&"breach_surface", str(auto["surface"]))
						body2.set_meta(&"breach_tol", 25.0)
						body2.add_to_group("breachable_wall")
						_known.append(body2)
						auto_count += 1
		for child in node.get_children():
			pending.append(child)
	print("[breach] installed=%d markers=%d auto=%d" % [
		count, by_name.size(), auto_count])
	return count


## 没进标记表的建筑件按网格名兜底。返回 {} 表示不可破坏。
static func _auto_profile(mesh_name: String) -> Dictionary:
	var s := mesh_name.to_lower()
	# 地形前缀先排：`Terrain_*` / `SM_Terrain_*` 就算名字里带 wall 也不是建筑。
	if s.begins_with("terrain") or s.begins_with("sm_terrain") \
			or s.begins_with("landscape") or s.contains("retaining"):
		return {}
	# 先认"明确的建筑 / 容器 / 墙体"，再排地形。
	# 旧顺序先跑地形词表，`SM_Container_Ground_*` 这种"摆在地面上的集装箱"
	# 会被 `ground` 误杀 —— 名字里的 Ground 说的是落地方式，不是地形；
	# 表现就是玩家对着集装箱打光一梭子，血量一点不掉。
	if s.contains("container"):
		return {"hp": AUTO_CONTAINER, "surface": "metal"}
	if s.contains("tank") or s.contains("silo") or s.contains("drum") \
			or s.contains("barrel") or s.contains("pipe"):
		return {"hp": AUTO_CONTAINER, "surface": "metal"}
	# 木料堆 / 杂物堆是装饰，不是墙；先排掉再给木板默认值。
	if s.contains("pile"):
		return {}
	if s.contains("wood") or s.contains("board") or s.contains("fence") \
			or s.contains("bag"):
		return {"hp": AUTO_BOARD, "surface": "wood"}
	if s.contains("roadblock"):
		return {"hp": AUTO_ROADBLOCK, "surface": "wood"}
	# 墙 / 楼 / 棚：名字已经说明是建筑件，不再让 `moulder` / `ground` 抢判。
	for kw in ["wall", "build", "house", "hut", "shed"]:
		if s.contains(kw):
			return {"hp": AUTO_WALL, "surface": "metal"}
	# 剩下的才是地形 / 山体 / 地面：这些确实不能被打掉。
	for bad in ["terrain", "rock", "stone", "cliff", "snow", "moulder",
			"ground", "spline", "track", "grass"]:
		if s.contains(bad):
			return {}
	return {"hp": AUTO_WALL, "surface": "metal"}


## 从子弹/爆炸命中体向上找到可破坏墙本体。
static func find_body(node: Node) -> StaticBody3D:
	var n := node
	while n != null:
		if n is StaticBody3D and (n.is_in_group("breachable_wall") \
				or n.has_meta(&"breach_hp")):
			return n as StaticBody3D
		n = n.get_parent()
	return null


static func id_of(body: StaticBody3D) -> String:
	var id := str(body.get_meta(&"breach_id", ""))
	return id if id != "" else str(body.name)


## 对单面墙结算一次伤害。返回 {id, hp, broken}；没打中/已破坏返回空字典。
## 爆炸与直射弹共用这一段，避免两套扣血逻辑漂移。
static func damage_body(body: StaticBody3D, amount: float, _pos: Vector3,
		weapon_id: String) -> Dictionary:
	if body == null or not is_instance_valid(body) or amount <= 0.0:
		return {}
	var hp := float(body.get_meta(&"breach_hp", 0.0))
	if hp <= 0.0:
		return {}
	hp = maxf(hp - amount, 0.0)
	body.set_meta(&"breach_hp", hp)
	var broken := hp <= 0.0
	if broken:
		_break_body(body, weapon_id)
	return {"id": id_of(body), "hp": hp, "broken": broken}


static func _break_body(body: StaticBody3D, weapon_id: String) -> void:
	if body == null or not is_instance_valid(body) or bool(body.get_meta(&"breach_terminal", false)):
		return
	body.set_meta(&"breach_terminal", true)
	body.remove_from_group("breachable_wall")
	body.collision_layer = 0
	body.collision_mask = 0
	var shape := body.get_node_or_null("S") as CollisionShape3D
	if shape != null:
		shape.disabled = true
	var render: LevelRender = null
	if body.has_meta(&"breach_render"):
		render = body.get_meta(&"breach_render") as LevelRender
	var center := body.get_meta(&"breach_center", body.global_position) as Vector3
	var tol := float(body.get_meta(&"breach_tol", 2.0))
	_pending_broken[id_of(body)] = {
		"center": center,
		"tol": tol,
		"render": render,
		"attempts": 0,
	}
	_apply_render_terminal(id_of(body), center, tol, render, body)
	CombatFX.impact(center, Vector3.UP, Color(0.75, 0.52, 0.28), "wood")
	print("[breach] %s by=%s terminal=visual_removed collision_removed" % [
		id_of(body), weapon_id])


## 新客户端进场快照：只发被扣过血/已破坏的墙。
static func collect_states(_tree: SceneTree) -> Array:
	var out: Array = []
	_flush_pending_broken()
	for body in _known:
		if body == null or not is_instance_valid(body):
			continue
		var max_hp := float(body.get_meta(&"breach_max_hp", 0.0))
		var hp := float(body.get_meta(&"breach_hp", 0.0))
		if max_hp <= 0.0:
			continue
		if hp < max_hp - 0.01:
			out.append([id_of(body), hp, hp <= 0.0])
	return out


static func apply_state(_tree: SceneTree, id: String, hp: float, broken: bool) -> bool:
	_flush_pending_broken()
	for body in _known:
		if body == null or not is_instance_valid(body):
			continue
		if id_of(body) != id:
			continue
		body.set_meta(&"breach_hp", maxf(hp, 0.0))
		if broken or hp <= 0.0:
			_break_body(body, "net")
		return true
	return false


static func flush_pending_broken() -> void:
	_flush_pending_broken()


## 测试夹具用它把受控墙体登记到本进程的快照表。
static func register_known(body: StaticBody3D) -> void:
	if body != null and is_instance_valid(body) and not _known.has(body):
		_known.append(body)


## 权威终态：视觉实例与碰撞形状都只改成"已移除"，不再走可逆的距离隐藏。
## 进场包早于渲染层就绪时，最多补几帧；正常一次调用就能落地。
static func _apply_render_terminal(id: String, center: Vector3, tol: float,
		render: LevelRender, body: StaticBody3D) -> bool:
	if render == null or not is_instance_valid(render):
		return false
	render.apply_instance_data()
	var res := render.destroy_instance_near(center, tol)
	if res.is_empty():
		return false
	if body.has_meta(&"breach_occlusion"):
		var occ: Object = body.get_meta(&"breach_occlusion") as Object
		if occ == null or not is_instance_valid(occ):
			occ = _find_occlusion(body)
			body.set_meta(&"breach_occlusion", occ)
		if occ != null and occ.has_method("destroy_instance"):
			for row in res.get("removed", []) as Array:
				var entry := row as Dictionary
				var mmi := render.get_node_or_null(str(entry.get("group", ""))) as MultiMeshInstance3D
				if mmi == null or mmi.multimesh == null:
					continue
				var idx := int(entry.get("index", -1))
				var xf := mmi.multimesh.get_instance_transform(idx)
				occ.call("destroy_instance", mmi.multimesh, idx, xf)
	_pending_broken.erase(id)
	return true


static func _flush_pending_broken() -> void:
	if _pending_broken.is_empty():
		return
	for id in _pending_broken.keys():
		var st: Dictionary = _pending_broken[id]
		var attempts := int(st.get("attempts", 0)) + 1
		st["attempts"] = attempts
		var body := _known_by_id(str(id))
		var render := st.get("render", null) as LevelRender
		if body != null and (render == null or not is_instance_valid(render)):
			render = _find_render(body)
			st["render"] = render
			body.set_meta(&"breach_render", render)
		if _apply_render_terminal(str(id), st.get("center", Vector3.ZERO) as Vector3,
				float(st.get("tol", 2.0)), render, body):
			continue
		_pending_broken[id] = st
		if attempts >= 240:
			push_warning("[breach] 渲染终态一直没找到可视实例：%s" % str(id))
			_pending_broken.erase(id)


static func _known_by_id(id: String) -> StaticBody3D:
	for body in _known:
		if body != null and is_instance_valid(body) and id_of(body) == id:
			return body
	return null


## 遮挡层是主场景的直接子节点：先按节点名 O(1) 命中，再沿父链找关卡根，
## 最后才回退到全树搜索。避免每面墙都递归扫一遍几万个节点的场景树。
static func _find_occlusion(node: Node) -> Node:
	if node == null or not is_instance_valid(node):
		return null
	var direct := node.get_node_or_null("LevelOcclusion")
	if direct != null:
		return direct
	var p := node.get_parent()
	while p != null:
		var hit := p.get_node_or_null("LevelOcclusion")
		if hit != null:
			return hit
		p = p.get_parent()
	var root := node.get_tree().root if node.get_tree() != null else null
	if root == null:
		return null
	for n in root.find_children("*", "LevelOcclusion", true, false):
		return n
	return null


static func _find_render(node: Node) -> LevelRender:
	if node == null or not is_instance_valid(node):
		return null
	var direct := node.get_node_or_null("LevelRender") as LevelRender
	if direct != null:
		return direct
	var p := node.get_parent()
	while p != null:
		var hit := p.get_node_or_null("LevelRender") as LevelRender
		if hit != null:
			return hit
		p = p.get_parent()
	var root := node.get_tree().root if node.get_tree() != null else null
	if root == null:
		return null
	for n in root.find_children("*", "LevelRender", true, false):
		var render := n as LevelRender
		if render != null:
			return render
	return null


static func damage_near(tree: SceneTree, pos: Vector3, radius: float, amount: float,
		weapon_id: String) -> int:
	if tree == null or amount <= 0.0:
		return 0
	var broken := 0
	for node in tree.get_nodes_in_group("breachable_wall"):
		var body := node as StaticBody3D
		if body == null or not is_instance_valid(body):
			continue
		var center := body.get_meta(&"breach_center", body.global_position) as Vector3
		var distance := center.distance_to(pos)
		if distance > radius:
			continue
		var hp := float(body.get_meta(&"breach_hp", 0.0))
		if hp <= 0.0:
			continue
		var dealt := amount * lerpf(1.0, 0.35, clampf(distance / radius, 0.0, 1.0))
		var res := damage_body(body, dealt, pos, weapon_id)
		if bool(res.get("broken", false)):
			broken += 1
	return broken


static func _default_hp(family: String) -> float:
	match family:
		"Pfb_WoodBoards", "Prfb_WoodBoards", "Pfb_WC_Board": return 75.0
		"Pfb_MetalBoard", "Prfb_MetalBoard": return 160.0
	return 0.0


static func _float_or(raw: Variant, fallback: float) -> float:
	var text := str(raw)
	return float(text) if text.is_valid_float() and float(text) > 0.0 else fallback
