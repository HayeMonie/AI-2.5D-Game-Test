extends SceneTree
## v2 选址探测：候选阵营安全区圆心的地形高度 / 射线落点 / 周围可站比例
const MAIN := "res://games/duckov/scenes/main.tscn"
const WAIT := 30
const ROOF_GAP := 3.0
const PTS := [
	["ally_P1", 250.0, -730.0], ["enemy_P1", 1710.0, -70.0],
	["ally_P2", 300.0, -700.0], ["enemy_P2", 1660.0, -100.0],
	["ally_P3", 200.0, -720.0], ["enemy_P3", 1760.0, -80.0],
	["ally_old", 227.7, -451.6],
]
var _main: Node3D = null
var _level: Node = null
var _terrain: Node = null
var _n := 0

func _initialize() -> void:
	var ps := load(MAIN) as PackedScene
	_main = ps.instantiate() as Node3D
	root.add_child(_main)
	_level = _main.get_node_or_null("LevelCollision")
	_terrain = _main.get_node_or_null("Terrain")

func _process(_d: float) -> bool:
	_n += 1
	if _n < WAIT:
		return false
	if _n > WAIT:
		return true
	for p in PTS:
		var pr := _probe(p[1], p[2])
		var ok := 0.0
		for r in [10.0, 30.0, 60.0, 85.0]:
			for d in 8:
				var a := float(d) / 8.0 * TAU
				var q := _probe(p[1] + cos(a) * r, p[2] + sin(a) * r)
				if bool(q["hit"]) and float(q["ground"]) <= float(q["terrain"]) + 3.0:
					ok += 1.0
		print("[v3] %-9s (%.0f, %.0f) 地形 %.2f 地面 %.2f hit=%s  站得住 %.0f%%" % [
			p[0], p[1], p[2], float(pr["terrain"]), float(pr["ground"]),
			str(bool(pr["hit"])), ok / 32.0 * 100.0])
	quit(0)
	return true

func _probe(x: float, z: float) -> Dictionary:
	var top := float(_level.get("level_max_y")) if _level != null else 100.0
	var bottom := float(_level.get("level_min_y")) if _level != null else -100.0
	var ty := 100.0
	if _terrain != null and _terrain.has_method("height_at"):
		ty = float(_terrain.call("height_at", x, z))
	var out := {"terrain": ty, "ground": ty, "hit": false}
	var space := _main.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, top + 12.0, z), Vector3(x, bottom - 12.0, z), 1)
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return out
	var hy := float((hit["position"] as Vector3).y)
	out["hit"] = true
	out["ground"] = ty if (hy < ty or hy > ty + ROOF_GAP) else hy
	return out