extends RefCounted
## AID.1 / A-05 掩体点（运行时侧）：读烘焙产物 data/nav/world/cover/cover_<cx>_<cz>.json，
## 按"离自己近 + 对当前威胁真能挡住 + 能探头"挑点；附近没有烘焙点时就地采样兜底。
##
## 对威胁的验证用实时射线（威胁眼高 → 掩体蹲高 0.9 m 必须被挡），所以门开了 / 墙塌了
## 烘焙点自然失效。探头位：半掩体站起来（1.5 m 可见）或左右横移 1.2 m 后可见。
## 同一个点同时只给一个单位（认领 6 s 过期）。

const NavDefs := preload("res://games/duckov/scripts/nav/nav_defs.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")

const LOW := 0.9
const HIGH := 1.5
const PEEK_SIDE := 1.2
const CLAIM_TIME := 6.0
const MASK := 1

static var _chunks := {}
static var _claims := {}


static func points_in_chunk(c: Vector2i) -> Array:
	if _chunks.has(c):
		return _chunks[c] as Array
	var out: Array = []
	var p := NavDefs.cover_path(c)
	if FileAccess.file_exists(p):
		var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
		if v is Dictionary:
			for row in (v as Dictionary).get("points", []) as Array:
				var r := row as Array
				out.append({"p": Vector3(r[0], r[1], r[2]), "n": Vector2(r[3], r[4]),
					"s": float(r[5]), "full": int(r[6]) == 1})
	_chunks[c] = out
	return out


static func points_near(pos: Vector3, radius: float) -> Array:
	var out: Array = []
	var c0 := NavDefs.chunk_of(pos - Vector3(radius, 0, radius))
	var c1 := NavDefs.chunk_of(pos + Vector3(radius, 0, radius))
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var c := Vector2i(cx, cz)
			if not NavDefs.valid(c):
				continue
			for e in points_in_chunk(c):
				if ((e as Dictionary)["p"] as Vector3).distance_to(pos) <= radius:
					out.append(e)
	return out


## 挑掩体。返回 {pos, peek, full, score, baked} 或空字典
static func best(host: Node3D, threat: Vector3, max_dist: float, exclude: Array[RID] = []) -> Dictionary:
	var me := host.global_position
	var st := host.get_world_3d().direct_space_state
	var cands: Array = []
	for e in points_near(me, max_dist):
		cands.append({"p": (e as Dictionary)["p"], "s": (e as Dictionary)["s"], "baked": true})
	if cands.size() < 3:
		for e in _sample_around(host, me, max_dist):
			cands.append(e)
	var eye := threat + Vector3(0.0, 1.2, 0.0)
	var best_d := {}
	var best_s := -INF
	var now := _now()
	var hid := host.get_instance_id()
	for e in cands:
		var p: Vector3 = (e as Dictionary)["p"]
		if not RaidZone.is_clear(p, 0.35):
			continue
		var key := _key(p)
		if _claims.has(key) and int((_claims[key] as Array)[0]) != hid and float((_claims[key] as Array)[1]) > now:
			continue
		var dt := Vector2(p.x - threat.x, p.z - threat.z).length()
		if dt < 4.0:
			continue
		# 掩体必须真的挡住当前威胁（蹲高被挡）
		if _clear(st, eye, p + Vector3(0.0, LOW, 0.0), exclude):
			continue
		var full := not _clear(st, eye, p + Vector3(0.0, HIGH, 0.0), exclude)
		var peek := _peek_pos(st, eye, p, threat, full, exclude)
		var dm := me.distance_to(p)
		var score := 0.5 * float((e as Dictionary)["s"]) + 0.3 * (1.0 - clampf(dm / maxf(max_dist, 1.0), 0.0, 1.0))
		score += 0.2 if dt >= 6.0 and dt <= 22.0 else 0.0
		score += 0.15 if peek != Vector3.INF else -0.3
		if score > best_s:
			best_s = score
			best_d = {"pos": p, "peek": peek, "full": full, "score": score, "baked": bool((e as Dictionary)["baked"])}
	if not best_d.is_empty():
		_claims[_key(best_d["pos"] as Vector3)] = [hid, now + CLAIM_TIME]
	return best_d


static func release(host: Node) -> void:
	var hid := host.get_instance_id()
	for k in _claims.keys():
		if int((_claims[k] as Array)[0]) == hid:
			_claims.erase(k)


## 这个掩体对当前威胁还有效吗（门开了 / 威胁绕过来了就失效）
static func still_covers(host: Node3D, cover_pos: Vector3, threat: Vector3, exclude: Array[RID] = []) -> bool:
	var st := host.get_world_3d().direct_space_state
	return not _clear(st, threat + Vector3(0.0, 1.2, 0.0), cover_pos + Vector3(0.0, LOW, 0.0), exclude)


static func _peek_pos(st: PhysicsDirectSpaceState3D, eye: Vector3, p: Vector3, threat: Vector3,
		full: bool, exclude: Array[RID]) -> Vector3:
	if not full:
		return p   # 半掩体：原地站起来就能打
	var to := Vector3(threat.x - p.x, 0.0, threat.z - p.z).normalized()
	var side := Vector3(-to.z, 0.0, to.x)
	for sgn in [1.0, -1.0]:
		var q := p + side * PEEK_SIDE * float(sgn)
		if not RaidZone.is_clear(q, 0.35):
			continue
		# 横移那一步本身不能撞墙
		if not _clear(st, p + Vector3(0.0, 1.0, 0.0), q + Vector3(0.0, 1.0, 0.0), exclude):
			continue
		if _clear(st, eye, q + Vector3(0.0, 1.2, 0.0), exclude):
			return q
	return Vector3.INF


## 附近没有烘焙掩体点：12 个方向 × 两圈就地采样，贴到导航网上
static func _sample_around(host: Node3D, me: Vector3, max_dist: float) -> Array:
	var out: Array = []
	var svc := NavServiceScript.of()
	for ring in [0.45, 0.85]:
		var r := max_dist * float(ring)
		for i in 12:
			var a := TAU * float(i) / 12.0
			var p := me + Vector3(cos(a) * r, 0.0, sin(a) * r)
			if svc != null:
				var q: Vector3 = svc.call("closest_point", p, "duck")
				if Vector2(q.x - p.x, q.z - p.z).length() > 1.5:
					continue
				p = Vector3(q.x, me.y if absf(q.y - me.y) < 1.0 else q.y, q.z)
			out.append({"p": p, "s": 0.3, "baked": false})
	return out


static func _clear(st: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3, exclude: Array[RID]) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a, b, MASK)
	q.exclude = exclude
	return st.intersect_ray(q).is_empty()


static func _key(p: Vector3) -> String:
	return "%d|%d" % [int(round(p.x * 2.0)), int(round(p.z * 2.0))]


static func _now() -> float:
	return Time.get_ticks_msec() * 0.001
