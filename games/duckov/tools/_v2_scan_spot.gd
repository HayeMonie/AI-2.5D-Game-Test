extends SceneTree
## v2 选点：给蓝队（左上）找一个站得住、且关于 C(980,-400) 镜像到右下后橙队也
## 站得住的安全区圆心。站不站得住以烘焙碰撞的射线为准 —— 这关的碰撞只有路基
## （Test_RoadMoulder），可玩矩形里 89% 是空的，矩形口径不能用来选点。

const R := 90.0
const C := Vector2(980.0, -400.0)
const A_RES := Vector2(702.09, 405.20)
const A_OUT := Vector2(1532.38, 884.39)

var _inst: Node = null
var _frames := 0


func _initialize() -> void:
	var ps := load("res://games/duckov/scenes/world_collision.scn") as PackedScene
	if ps == null:
		print("[scan] load fail")
		quit()
		return
	_inst = ps.instantiate()
	root.add_child(_inst)


func _playable(p: Vector2, m: float) -> bool:
	if p.x >= -40.0 + m and p.x <= 1200.0 - m and p.y >= -950.0 + m and p.y <= 260.0 - m:
		return true
	if p.x >= 1200.0 + m and p.x <= 2180.0 - m and p.y >= -950.0 + m and p.y <= -60.0 - m:
		return true
	return false


func _norm(p: Vector2, ax: Vector2) -> float:
	var dx := (p.x - C.x) / ax.x
	var dz := (p.y - C.y) / ax.y
	return sqrt(dx * dx + dz * dz)


func _ground(ss: PhysicsDirectSpaceState3D, p: Vector2, top: float, bot: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, top, p.y), Vector3(p.x, bot, p.y))
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit: Dictionary = ss.intersect_ray(q)
	if hit.is_empty():
		return NAN
	var hp: Vector3 = hit["position"]
	return hp.y


## 圆心必须站得住；返回 [ok, 圆心 y, r=45 命中数, r=90 命中数]
## 项目里既有的判据（rust_zone_scan）是"圆心 40 m 内可通行"，所以先看 r=45
func _check(ss: PhysicsDirectSpaceState3D, c: Vector2, top: float, bot: float) -> Array:
	var yc := _ground(ss, c, top, bot)
	if is_nan(yc):
		return [false, 0.0, 0.0, 0.0]
	var n45 := 0
	var n90 := 0
	for i in 8:
		var a := TAU * float(i) / 8.0
		if not is_nan(_ground(ss, c + Vector2(cos(a), sin(a)) * R * 0.5, top, bot)):
			n45 += 1
		if not is_nan(_ground(ss, c + Vector2(cos(a), sin(a)) * R, top, bot)):
			n90 += 1
	return [true, yc, float(n45), float(n90)]


func _physics_process(_d: float) -> bool:
	_frames += 1
	if _frames < 10:
		return false
	var ss: PhysicsDirectSpaceState3D = _inst.get_world_3d().direct_space_state
	var top := float(_inst.get("level_max_y")) + 60.0
	var bot := float(_inst.get("level_min_y")) - 60.0
	var out: Array[Dictionary] = []
	var x := -40.0
	while x <= 960.0:
		var z := -950.0
		while z <= -410.0:
			var c := Vector2(x, z)
			if _playable(c, R + 10.0) and _norm(c, A_RES) > 1.12 and _norm(c, A_OUT) < 0.88:
				var m := C * 2.0 - c
				if _playable(m, R + 10.0):
					var ca: Array = _check(ss, c, top, bot)
					if bool(ca[0]):
						var cb: Array = _check(ss, m, top, bot)
						if bool(cb[0]):
							out.append({"c": c, "m": m, "rim": float(ca[2]) + float(cb[2]),
								"rim90": float(ca[3]) + float(cb[3]),
								"tl": (x + 40.0) + (z + 950.0), "ya": float(ca[1]), "yb": float(cb[1]),
								"nr": _norm(c, A_RES), "no": _norm(c, A_OUT)})
			z += 20.0
		x += 20.0
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if float(a["rim"]) != float(b["rim"]):
			return float(a["rim"]) > float(b["rim"])
		return float(a["tl"]) < float(b["tl"]))
	print("[scan] candidates=%d" % out.size())
	for i in mini(out.size(), 30):
		var d: Dictionary = out[i]
		var c: Vector2 = d["c"]
		var m: Vector2 = d["m"]
		print("[scan] ally=(%.0f,%.0f) enemy=(%.0f,%.0f) rim45=%d rim90=%d y=(%.2f,%.2f) n_res=%.2f n_out=%.2f tl=%.0f" % [
			c.x, c.y, m.x, m.y, int(d["rim"]), int(d["rim90"]), float(d["ya"]), float(d["yb"]),
			float(d["nr"]), float(d["no"]), float(d["tl"])])
	return true
