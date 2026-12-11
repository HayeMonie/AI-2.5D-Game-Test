extends Node3D
## 分区内容烟雾测试（v3 · `docs/01_策划设计/锈潮_分区内容与地标_设计文档_v3.md` §8；
## v4 外围作废后按三层 + 野外改口径，见 `docs/01_策划设计/锈潮_三分区与敌人分区归属_设计文档_v4.md`）。
##
## 跑**真实主场景**：真地标节点、真掉落、真 ZoneMap，不 mock 分区。
## 要回答的四件事：
##   档位  越往里越肥（件数 / 品质倍率沿 野外 / 资源区 / 能源区 / 主城单调递增）
##   地标  三层各有地标，且落在本层分区里（不是摆错层）
##   掉落  每层都撒到了东西，箱子规格按层递增
##   反馈  "断电 / 断供"这两件 v2 的机制在 v3 里第一次看得见（顶灯灭 / 烟囱停烟）
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/s9_zone_content_smoke.tscn

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
## v3 §2.2 的撒点计划（地上坨 / 箱子），只用来对"每层都撒到了"做下界判定。
## v4：外围作废，资源区接下原外围那一档（最肥的那档归主城，资源区是"跑一趟够用"）
const LOOT_PLAN := {
	"resource": {"piles": 10, "boxes": 4},
	"energy": {"piles": 6, "boxes": 3},
	"city": {"piles": 3, "boxes": 2},
}
## v3 §5 六种地标：kind → 该落的层 id。v4：原外围的哨站 / 路障搬进资源区最外圈
const LANDMARK_KINDS := {
	"city_wall": "city",
	"city_tower": "city",
	"energy_pylon": "energy",
	"resource_silo": "resource",
	"resource_depot": "resource",
	"resource_barricade": "resource",
}
## 机密文件只落这两层（v3 §3）
const SECRET_LAYERS := [ZoneMap.Layer.ENERGY, ZoneMap.Layer.CITY]

var _asserts := 0
var _fails := 0
var _player: Player = null


func _ready() -> void:
	add_child((load(MAIN_SCENE) as PackedScene).instantiate())
	await _sec(3.0)
	_player = get_tree().get_first_node_in_group("player") as Player
	if _player == null:
		print("[s9-zone-content-smoke] 主场景没跑起来，测不了")
		get_tree().quit(1)
		return
	await _phase_tier()
	await _phase_landmarks()
	await _phase_loot()
	await _phase_signal()
	await _phase_feedback()
	print("[s9-zone-content-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- ① 档位单调

func _phase_tier() -> void:
	print("[s9-zone-content-smoke] --- ① 掉落档位：越往里越肥 ---")
	var prev_n := -1.0
	var prev_q := -1.0
	var ok := true
	var line := ""
	# v4：层号是 野外 -1 → 资源区 1 → 能源区 2 → 主城 3（外围 0 已作废）
	#     野外与资源区同为基准档 1.00，所以只判"不递减"，内层仍要严格更高
	for i in [-1, 1, 2, 3]:
		var n := LootService.zone_item_mult(i)
		var q := LootService.zone_quality_mult(i)
		line += "%s %.2f/%.2f " % [ZoneMap.layer_name(i), n, q]
		if n < prev_n or q < prev_q:
			ok = false
		prev_n = n
		prev_q = q
	_check("件数倍率与品质倍率都从外到里单调递增", ok, line)
	_check("野外与资源区都是基准档 1.00（不额外加成）",
		absf(LootService.zone_item_mult(ZoneMap.WILD) - 1.0) < 0.001
		and absf(LootService.zone_quality_mult(ZoneMap.WILD) - 1.0) < 0.001
		and absf(LootService.zone_item_mult(ZoneMap.Layer.RESOURCE) - 1.0) < 0.001
		and absf(LootService.zone_quality_mult(ZoneMap.Layer.RESOURCE) - 1.0) < 0.001,
		"野外 %.2f / %.2f ｜ 资源区 %.2f / %.2f" % [
			LootService.zone_item_mult(ZoneMap.WILD),
			LootService.zone_quality_mult(ZoneMap.WILD),
			LootService.zone_item_mult(ZoneMap.Layer.RESOURCE),
			LootService.zone_quality_mult(ZoneMap.Layer.RESOURCE)])


# ---------------------------------------------------------------- ② 地标

func _phase_landmarks() -> void:
	print("[s9-zone-content-smoke] --- ② 三层地标：有、且落在本层 ---")
	var marks := get_tree().get_nodes_in_group("landmark")
	var by_kind := {}
	for n in marks:
		var k := str(n.get_meta("lm_kind", ""))
		by_kind[k] = int(by_kind.get(k, 0)) + 1
	_check("场上摆出了地标（v3 §5）", marks.size() > 0, "共 %d 座" % marks.size())
	for kind in LANDMARK_KINDS:
		var want: String = LANDMARK_KINDS[kind]
		var got := int(by_kind.get(kind, 0))
		_check("%s 地标摆出来了（≥1 座）" % kind, got >= 1, "%d 座" % got)
		var wrong := 0
		for n in marks:
			if str(n.get_meta("lm_kind", "")) != kind:
				continue
			var z := ZoneMap.zone_at((n as Node3D).global_position)
			if str(z.get("id", "")) != want:
				wrong += 1
		_check("%s 全部落在 %s 分区里（没摆错层）" % [kind, want], wrong == 0,
			"错位 %d 座" % wrong)
	var depots := 0
	var on_map := 0
	for n in marks:
		if str(n.get_meta("lm_kind", "")) != "resource_depot":
			continue
		depots += 1
		if n.is_in_group("map_marker"):
			on_map += 1
	_check("资源区补给点进 map_marker 组（大地图上报得出点）",
		depots > 0 and on_map == depots, "%d/%d" % [on_map, depots])


# ---------------------------------------------------------------- ③ 掉落按层

func _phase_loot() -> void:
	print("[s9-zone-content-smoke] --- ③ 掉落按层撒：三层都有东西 ---")
	var items := {}
	var boxes := {}
	var outside := 0
	for n in get_tree().get_nodes_in_group("world_items"):
		var zid := str(ZoneMap.zone_at((n as Node3D).global_position).get("id", "-"))
		items[zid] = int(items.get(zid, 0)) + 1
		if not LOOT_PLAN.has(zid):
			outside += 1
	for n in get_tree().get_nodes_in_group("loot_containers"):
		var lc := n as LootContainer
		var zid := str(ZoneMap.zone_at((n as Node3D).global_position).get("id", "-"))
		boxes[zid] = int(boxes.get(zid, 0)) + 1
	for id in LOOT_PLAN:
		var plan: Dictionary = LOOT_PLAN[id]
		_check("%s 撒到了地上坨（计划 %d 坨的件数）" % [id, int(plan.get("piles", 0))],
			int(items.get(id, 0)) >= 1, "实到 %d 件" % int(items.get(id, 0)))
		_check("%s 撒到了箱子（计划 %d 个）" % [id, int(plan.get("boxes", 0))],
			int(boxes.get(id, 0)) >= 1, "实到 %d 个" % int(boxes.get(id, 0)))
	_check("没有掉落掉到三层之外（落点一律走 ZoneMap.sample_at）",
		outside == 0, "层外 %d 件" % outside)
	# 箱子规格按层递增：资源区只有纸箱 / 小箱，主城只有大箱
	var resource_small := true
	var city_big := true
	for n in get_tree().get_nodes_in_group("loot_containers"):
		var lc := n as LootContainer
		if lc == null or lc.data == null:
			continue
		var zid := str(ZoneMap.zone_at(lc.global_position).get("id", "-"))
		if zid == "resource" and lc.data.id != "container_paper_box" \
				and lc.data.id != "container_s":
			resource_small = false
		if zid == "city" and lc.data.id != "container_l":
			city_big = false
	_check("资源区的箱子是纸箱 / 小箱（不提前给肥箱）", resource_small, "")
	_check("主城的箱子是大箱（全场最肥）", city_big, "")


# ---------------------------------------------------------------- ④ 信号源分层

func _phase_signal() -> void:
	print("[s9-zone-content-smoke] --- ④ 信号源分层：机密文件不落浅层 ---")
	var bad_secret := 0
	var bad_valuable := 0
	var seen := {}
	for i in 24:
		var p := SignalService.zone_anchor(SignalService.KIND_SECRET, i)
		var at := Vector3(p.x, 0.0, p.y)
		var layer := ZoneMap.layer_at(at)
		seen[ZoneMap.layer_name(layer)] = int(seen.get(ZoneMap.layer_name(layer), 0)) + 1
		if not SECRET_LAYERS.has(layer):
			bad_secret += 1
		var q := SignalService.zone_anchor(SignalService.KIND_VALUABLE, i)
		if ZoneMap.layer_at(Vector3(q.x, 0.0, q.y)) == ZoneMap.WILD:
			bad_valuable += 1
	_check("机密文件只落能源区 / 主城（24 次采样）", bad_secret == 0,
		"越界 %d 次 ｜ %s" % [bad_secret, _fmt(seen)])
	_check("珍贵物资不落野外（三层以外不值得跑）", bad_valuable == 0,
		"落野外 %d 次" % bad_valuable)


# ---------------------------------------------------------------- ⑤ 状态反馈

func _phase_feedback() -> void:
	print("[s9-zone-content-smoke] --- ⑤ 地标状态反馈：断电灭灯 / 断供停烟 ---")
	var lamps := _meshes("energy_pylon", "SphereMesh")
	var smokes := _smoke_meshes()
	_check("输电塔顶灯找得到（每座塔一盏）", lamps.size() >= 1, "%d 盏" % lamps.size())
	_check("料仓烟囱的烟找得到（每座料仓一股）", smokes.size() >= 1,
		"%d 股" % smokes.size())
	if lamps.is_empty() or smokes.is_empty():
		return
	ZoneMap.set_energy_cut("energy", true)
	ZoneMap.set_supply_cut("resource", true)
	await _sec(0.9)
	var lit := 0
	for m in lamps:
		if m.visible:
			lit += 1
	var puffing := 0
	for m in smokes:
		if m.visible:
			puffing += 1
	_check("断电后输电塔顶灯灭（ZoneMap.energy_cut）", lit == 0,
		"还亮着 %d/%d 盏" % [lit, lamps.size()])
	_check("断供后烟囱停烟（ZoneMap.supply_cut）", puffing == 0,
		"还在冒 %d/%d 股" % [puffing, smokes.size()])
	ZoneMap.set_energy_cut("energy", false)
	ZoneMap.set_supply_cut("resource", false)
	await _sec(0.9)
	var back := 0
	for m in lamps:
		if m.visible:
			back += 1
	var back_smoke := 0
	for m in smokes:
		if m.visible:
			back_smoke += 1
	_check("恢复供能后顶灯重新亮（反馈是可逆的）", back == lamps.size(),
		"%d/%d 盏" % [back, lamps.size()])
	_check("恢复产出后烟囱重新冒烟", back_smoke == smokes.size(),
		"%d/%d 股" % [back_smoke, smokes.size()])


# ---------------------------------------------------------------- 小工具

## 某一种地标下面的指定 Mesh 类型（顶灯是塔上唯一的 SphereMesh）
func _meshes(kind: String, mesh_class: String) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for n in get_tree().get_nodes_in_group("landmark"):
		if str(n.get_meta("lm_kind", "")) != kind:
			continue
		for m in (n as Node).find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi != null and mi.mesh != null and mi.mesh.get_class() == mesh_class:
				out.append(mi)
	return out


## 烟柱：半透明的那块（料仓上唯一的 alpha < 1 的 mesh）
func _smoke_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for n in get_tree().get_nodes_in_group("landmark"):
		if str(n.get_meta("lm_kind", "")) != "resource_silo":
			continue
		for m in (n as Node).find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi == null or mi.material_override == null:
				continue
			var mat := mi.material_override as StandardMaterial3D
			if mat != null and mat.albedo_color.a < 0.999:
				out.append(mi)
	return out


func _fmt(d: Dictionary) -> String:
	var s := ""
	for k in d:
		s += "%s×%d " % [k, int(d[k])]
	return s


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
