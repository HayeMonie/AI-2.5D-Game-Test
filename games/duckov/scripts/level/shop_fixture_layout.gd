extends RefCounted
## Layout adapters belong here. Inventory, access and visuals stay on each fixture, not the store.
const Fixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")
const Rules := preload("res://games/duckov/scripts/net/net_defs.gd")
const LAYOUT := [
	["Pantry1","PANTRY_01","pantry","食品架 · 罐头区",1.2,["food_bean_can","food_biscuit"]],
	["Pantry2","PANTRY_02","pantry","食品架 · 饼干区",1.2,["food_biscuit"]],
	["Island","ISLAND_01","island","促销架",1.0,["food_chocalate","food_bean_can"]],
	["Cooler1","COOLER_01","cooler","饮料冷柜 01",1.6,["drink_water"]],
	["Cooler2","COOLER_02","cooler","饮料冷柜 02",1.6,["drink_water","food_soda"]],
	["Cooler3","COOLER_03","cooler","饮料冷柜 03",1.6,["food_soda"]],
	["Checkout","TILL_01","till","收银机钱箱",1.8,["cash"]],
]
const FAMILY := {"drink_water":"P01","food_soda":"P01","food_biscuit":"P02","food_chocalate":"P02","food_bean_can":"P03","cash":"cash"}

static func install(store: Node3D, room: Rect2, fixed: bool, prefix: String) -> void:
	var kit := store.get_node_or_null("Interior/ShopKit")
	if kit == null: return
	var svc := store.get_tree().get_first_node_in_group(Rules.GROUP_SERVICE)
	var authoritative := Rules.simulates(int(svc.get("role"))) if svc else store.multiplayer.is_server()
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var manifest := _manifest(rng, fixed, authoritative)
	for i in LAYOUT.size():
		var spec: Array = LAYOUT[i]
		if Fixture.find(store.get_tree(),prefix + "/" + str(spec[1])) != null:
			push_error("Duplicate shop cabinet ID: %s/%s" % [prefix,spec[1]])
			continue
		var f := Fixture.new()
		f.name = "SearchFixture"
		kit.get_node(spec[0]).add_child(f)
		f.setup(prefix + "/" + str(spec[1]), spec[2], spec[3], spec[4], _rows(manifest[i], rng, fixed), store, room)

static func restock_preview(store: Node3D, prefix: String, seed_value: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = ("%d/%s/1" % [seed_value, prefix]).hash()
	var manifest := _manifest(rng, false, true)
	for i in LAYOUT.size():
		var f := Fixture.find(store.get_tree(), prefix + "/" + str(LAYOUT[i][1])) as Fixture
		if f != null:
			f.replace_preview_stock(_rows(manifest[i], rng, false), LAYOUT[i][2] == "till")

static func _manifest(rng: RandomNumberGenerator, fixed: bool, authoritative: bool) -> Array:
	var manifest: Array = []
	for i in LAYOUT.size():
		manifest.append([])
	if not authoritative:
		return manifest
	if fixed:
		for i in LAYOUT.size():
			manifest[i] = LAYOUT[i][5].duplicate()
		return manifest
	# One budget per store per raid, including the two guaranteed categories.
	manifest[rng.randi_range(0,2)].append("food_biscuit")
	manifest[rng.randi_range(3,5)].append("drink_water")
	var candidates: Array = []
	for i in LAYOUT.size():
		for product in LAYOUT[i][5]:
			if not manifest[i].has(product):
				candidates.append([i, product])
	for j in rng.randi_range(4,7):
		var n := rng.randi_range(0,candidates.size()-1)
		var draw: Array = candidates.pop_at(n)
		manifest[draw[0]].append(draw[1])
	return manifest

static func _rows(products: Array, rng: RandomNumberGenerator, fixed: bool) -> Array:
	var items: Array = []
	for j in products.size():
		var product: String = products[j]
		items.append([j+1, product, (35 if fixed else rng.randi_range(15,55)) if product=="cash" else 1, FAMILY[product]])
	return items

## Per-player focus; never shared between observers. Retain a close tie for 150 ms, but never
## hold a target that is no longer in range, on the allowed side, or pointed at.
var _best: Fixture
var _challenger: Fixture
var _since := 0
var _marked: Fixture
var status := ""
var blocked_by_busy_fixture := false
var _order_key := ""

func options(p: Node3D, out: Array) -> void:
	var rows: Array = []
	var best_note: Fixture
	var note_score := INF
	for f: Fixture in p.get_tree().get_nodes_in_group(Fixture.GROUP):
		var weight := f.score(p)
		if not is_finite(weight): continue
		if not f.available():
			if weight < note_score:
				best_note = f
				note_score = weight
			continue
		rows.append({"kind":"store_fixture","node":f,"label":f.action_label(),"priority":5,"score":weight})
	rows.sort_custom(func(a: Dictionary,b: Dictionary)->bool:
		if is_equal_approx(a.score,b.score): return str(a.node.fixture_id)<str(b.node.fixture_id)
		return a.score < b.score)
	# A clearly aimed empty/busy cabinet must never silently select its neighbour.
	if best_note != null and not rows.is_empty() and note_score + 0.035 < float(rows[0].score):
		rows.clear()
	blocked_by_busy_fixture = best_note != null and best_note.user_id != 0 and rows.is_empty()
	if not rows.is_empty():
		var new_best: Fixture = rows[0].node
		var old_index := -1
		for i in rows.size():
			if rows[i].node == _best: old_index = i
		if new_best != _best and old_index > 0 and rows[old_index].score-rows[0].score < 0.25:
			if _challenger != new_best:
				_challenger = new_best
				_since = Time.get_ticks_msec()
			if Time.get_ticks_msec() - _since < 150:
				rows.push_front(rows.pop_at(old_index))
		_best = rows[0].node
		if _best == new_best: _challenger = null
	else:
		_best = null
		_challenger = null
	var at := out.size()
	for i in out.size():
		if int(out[i].priority) > 5: at = i; break
	# Looking at the actual door in its reach gives it priority over adjacent shelving.
	if not out.is_empty() and out.back().kind == "building_door":
		var door: Node3D = out.back().node
		var point: Vector3 = door.to_global(door.call("_middle"))
		var aim: Vector3 = p.call("get_aim_point")
		if Vector2(aim.x-point.x,aim.z-point.z).length() < 0.9:
			at = out.size()
	for i in rows.size(): out.insert(at+i,rows[i])
	# A scroll selection belongs to the current candidate list, not the next cabinet reached.
	if p.call("owns_local_ui"):
		var key := ""
		for row in rows: key += "|" + str(row.node.fixture_id)
		if key != _order_key: p.set("_e_index",0)
		_order_key = key
		var index := clampi(int(p.get("_e_index")),0,maxi(0,out.size()-1))
		var selected: Fixture
		if not out.is_empty() and out[index].kind=="store_fixture": selected = out[index].node
		var note := best_note.status_note() if best_note != null and (rows.is_empty() or note_score < float(rows[0].score)) else ""
		if selected != null: note = ""
		highlight(p, selected if selected != null else (best_note if not note.is_empty() else null), selected != null, note)

func highlight(p: Node3D, target: Fixture, selected: bool, note: String) -> void:
	if is_instance_valid(_marked) and target != _marked: _marked.mark(null,false,"")
	_marked = target
	status = note
	if target != null: target.mark(p,selected,note)
