extends Node3D
## BUG.53 / BUG.54：terrain 绝对平坦后，运行时贴地对象是否仍有支撑。
##
## 不检查"y 必须等于 0"（建筑地板、机坪、车顶本来就可能高于 terrain），
## 而是从物体下方打一条短射线：脚下 6 m 内必须有支撑面。
## 这样既能抓住压平后悬空的机坪 / 商店 / 掉落，也不会误伤站在建筑地板上的对象。
##
## 用法：godot --headless --path <proj> res://games/duckov/tools/terrain_landing_probe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_截图/BUG-53_落点审计.json"
const GROUPS := {
	"helipad": 0.40,
	"world_items": 1.20,
	"loot_containers": 1.20,
	"shop_site": 0.70,
	"vehicle_shop_site": 0.70,
	"vehicle": 1.50,
	"parking_lot": 0.50,
}

var _checks := 0
var _fails := 0
var _rows: Array[Dictionary] = []


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	for _i in 900:
		await get_tree().physics_frame
		if get_tree().get_first_node_in_group("player") != null:
			break
	await get_tree().create_timer(1.0).timeout
	var space := get_world_3d().direct_space_state
	for group in GROUPS:
		var limit := float(GROUPS[group])
		for node in get_tree().get_nodes_in_group(group):
			_check_support(space, group, node as Node3D, limit)
	_write()
	print("[landing] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check_support(space: PhysicsDirectSpaceState3D, group: String, node: Node3D,
		max_gap: float) -> void:
	if node == null or not is_instance_valid(node):
		return
	var p := node.global_position
	var start := Vector3(p.x, p.y + 0.05, p.z)
	var q := PhysicsRayQueryParameters3D.create(start, Vector3(p.x, p.y - 6.0, p.z), 1)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var excludes: Array[RID] = []
	if node is CollisionObject3D:
		excludes.append((node as CollisionObject3D).get_rid())
	q.exclude = excludes
	var hit := space.intersect_ray(q)
	var gap := INF
	if not hit.is_empty():
		gap = start.y - float((hit["position"] as Vector3).y)
	var ok := gap <= max_gap
	_checks += 1
	if not ok:
		_fails += 1
	_rows.append({
		"group": group, "name": str(node.name), "ok": ok,
		"position": str(p), "gap": gap, "max_gap": max_gap,
		"hit": "" if hit.is_empty() else str(hit.get("collider", "")),
	})
	if not ok:
		print("[landing] FAIL %-18s %-28s y=%.2f gap=%.2f > %.2f" % [
			group, str(node.name), p.y, gap, max_gap])


func _write() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT.get_base_dir()))
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({
		"pass": _fails == 0, "checks": _checks, "fails": _fails, "rows": _rows,
	}, "\t"))
	f.close()
	print("[landing] 报告 %s" % OUT)
