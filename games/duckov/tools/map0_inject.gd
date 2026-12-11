extends SceneTree
## MAP.0 —— 门禁有牙回归的**产物层**缺陷注入器。
##
## map0_make_synth.gd 的 --defect 只能在"源场景"这一层做坏（多加一个盒子、少写
## 一个字段）。但有几条门禁看的是**烘焙产物**，源场景再怎么改也碰不到它们的判据：
##
##   * airwall    空气墙 = 碰撞层比渲染层多一块。level_audit 的 _check_airwall
##                比对的是烘焙报告 instances.csv（solid=Y 的 AABB）与渲染产物的
##                group_aabbs。源场景里加盒子，渲染层一定也跟着加一块，永远红不了，
##                所以只能往 instances.csv 里塞一条"渲染层没有"的实体。
##   * doorblock  门洞堵死 = 门洞 prism 里多出碰撞体。判据是 level_audit 拿
##                真实 PhysicsServer 朝门洞打射线（_hit），只有往碰撞产物
##                <id>_collision.scn 里加 StaticBody3D 才拦得住。
##   * pit        坑洞 = 高度场里有一圈走不出去的洼地。bake_terrain 自带填坑
##                （_fill_pits，优先洪水 + 0.7 m 台阶），源场景围出一圈高台会被
##                自动垫平，所以坑只能挖在产物 <id>_terrain_height.res 上。
##   * chunkmiss  切块丢失 = 清单里写了、文件没了。判据是 level_stream_audit 的
##                _check_files，删掉一个 <id>_collision_<cx>_<cz>.scn 即可。
##
## 用法（在烘焙链的对应环节之后跑，见 tools/ci/map0_gate_probe.py 的 build()）：
##   godot --headless --path . --script res://games/duckov/tools/map0_inject.gd \
##         -- --level m0bad_airwall --defect airwall
##   ... -- --level m0bad_doorblock --defect doorblock
##   ... -- --level m0bad_pit --defect pit
##   ... -- --level m0bad_chunkmiss --defect chunkmiss
## 退出码：0 = 注入成功；2 = 参数/产物缺失（不是门禁判红，是链路没跑通）。

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")

var _id := ""
var _defects: Array[String] = []
var _cfg = null


func _initialize() -> void:
	_id = _arg("--level", "")
	for p in _arg("--defect", "").split(","):
		var d := (p as String).strip_edges()
		if not d.is_empty():
			_defects.append(d)
	if _id.is_empty() or _defects.is_empty():
		print("[map0-inject] FAIL 用法：-- --level <id> --defect <airwall|doorblock|pit|chunkmiss>")
		quit(2)
		return
	_cfg = LevelRegistry.load_config(_id)
	if _cfg == null:
		print("[map0-inject] FAIL 配置不存在：%s" % _id)
		quit(2)
		return
	for d in _defects:
		var e := ""
		match d:
			"airwall":
				e = _airwall()
			"doorblock":
				e = _doorblock()
			"pit":
				e = _pit()
			"chunkmiss":
				e = _chunkmiss()
			_:
				e = "不认识的缺陷：%s" % d
		if not e.is_empty():
			print("[map0-inject] FAIL %s：%s" % [d, e])
			quit(2)
			return
		print("[map0-inject] ok %s <- %s" % [_id, d])
	quit(0)


# ---------- airwall：往烘焙报告里塞一条渲染层没有的实体 ----------

## 位置放在关卡矩形外（200,200）：_check_airwall 用的是不过滤作用域的 _solid，
## 而尺度 / 悬空 / 可达三条都只算矩形内的实体，这样红只落在空气墙一条上。
## category 写 prop：掩码门禁按 category=structure 挑建筑参照，别顺手带红它。
func _airwall() -> String:
	var p := "%s/instances.csv" % _cfg.reports_dir
	if not FileAccess.file_exists(p):
		return "没有烘焙报告：%s" % p
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return "读不了：%s" % p
	var head := (f.get_line() as String).strip_edges()
	f.close()
	var c := Vector3(200.0, 1.5, 200.0)
	var s := Vector3(4.0, 3.0, 4.0)
	var row := {
		"name": "Prop_Airwall_Debug", "tile": "0", "category": "prop", "reason": "prop",
		"solid": "Y", "footprint": "4.000",
		"min_x": "%.3f" % (c.x - s.x * 0.5), "min_y": "%.3f" % (c.y - s.y * 0.5),
		"min_z": "%.3f" % (c.z - s.z * 0.5),
		"max_x": "%.3f" % (c.x + s.x * 0.5), "max_y": "%.3f" % (c.y + s.y * 0.5),
		"max_z": "%.3f" % (c.z + s.z * 0.5),
	}
	var cols: Array[String] = []
	for k in head.split(","):
		cols.append(str(row.get((k as String).strip_edges(), "")) as String)
	var g := FileAccess.open(p, FileAccess.READ_WRITE)
	if g == null:
		return "写不了：%s" % p
	g.seek_end()
	g.store_line(",".join(cols))
	g.close()
	return ""


# ---------- doorblock：往碰撞产物里塞一块堵门盒子 ----------

## 盒子只占门洞 prism 沿"穿门轴"的**外半边**：门洞落脚面是按 5 个探点取中位算的
## （_door_floor），全占满的话盒心那条从盒子内部往下打，中位取到盒顶 2.85 m，
## 三个抽样高度（+0.5/1.0/1.6）就都超过 prism 顶被 continue 掉 —— 门反而"通过"。
## 只占外半边时，5 个探点里 3 个落在空侧、中位回到真实地面 0 m，而横穿射线从盒心
## 打出去正好撞上这块盒子，door_pass 才会红。
func _doorblock() -> String:
	var box := _first_door_prism()
	if box == AABB():
		return "doors.csv 里没有 keep=Y 的门洞"
	if not FileAccess.file_exists(_cfg.collision_out):
		return "没有碰撞产物：%s" % _cfg.collision_out
	var raw := load(_cfg.collision_out)
	if not (raw is PackedScene):
		return "碰撞产物不是 PackedScene：%s" % _cfg.collision_out
	var root: Node = (raw as PackedScene).instantiate()
	if root == null:
		return "碰撞产物实例化失败"
	var b := _half_box(box)
	var body := StaticBody3D.new()
	body.name = "Wall_DoorBlock_Debug"
	body.transform = Transform3D(Basis.IDENTITY, b.get_center())
	var shape := CollisionShape3D.new()
	shape.name = "Shape_DoorBlock_Debug"
	var bs := BoxShape3D.new()
	bs.size = b.size
	shape.shape = bs
	body.add_child(shape)
	root.add_child(body)
	# pack() 只存 owner 指向根的节点：body 与 shape 都得挂到 root 名下
	body.owner = root
	shape.owner = root
	var ps := PackedScene.new()
	if ps.pack(root) != OK:
		return "pack 失败"
	var err := ResourceSaver.save(ps, _cfg.collision_out)
	root.free()
	if err != OK:
		return "存盘失败(err=%d)：%s" % [err, _cfg.collision_out]
	return ""


## 门洞 prism 沿穿门轴的外半边（往 + 轴方向），Y 与另一条水平轴保持满尺寸
func _half_box(box: AABB) -> AABB:
	var dir := _through_axis(box)
	var out := AABB(box.position, box.size)
	var pad := 0.05
	var c := box.get_center()
	if absf(dir.x) > 0.5:
		var x0: float = c.x + 0.3
		out.position.x = x0
		out.size.x = box.end.x + pad - x0
	else:
		var z0: float = c.z + 0.3
		out.position.z = z0
		out.size.z = box.end.z + pad - z0
	return out


## 与 level_audit._through_axis 同一口径：穿门方向 = 最短的水平轴
func _through_axis(box: AABB) -> Vector3:
	return Vector3(1.0, 0.0, 0.0) if box.size.x <= box.size.z else Vector3(0.0, 0.0, 1.0)


func _first_door_prism() -> AABB:
	var p := "%s/doors.csv" % _cfg.reports_dir
	if not FileAccess.file_exists(p):
		return AABB()
	for r in _csv(p):
		var d := r as Dictionary
		if (d.get("keep", "N") as String) != "Y":
			continue
		var mn := Vector3(_f(d, "min_x"), _f(d, "min_y"), _f(d, "min_z"))
		var mx := Vector3(_f(d, "max_x"), _f(d, "max_y"), _f(d, "max_z"))
		return AABB(mn, mx - mn)
	return AABB()


# ---------- pit：在高度场产物上挖一个走不出去的洼地 ----------

## 挖在 (20,-20)、半径 4 m、下挖 3 m：周边地面约 0 m，坑沿比坑底高 3 m，远超
## terrain_pit_audit 的 STEP=0.7，BFS 反向推不回边界 → 红。
## 半径压到 4 m 是为了让 level_audit 的可达性（格距 4 m）只被牵连 1~2 格，
## 不至于把"坑洞"和"可达"两条门禁糊在一起。
func _pit() -> String:
	var p: String = _cfg.terrain_height_out
	if not FileAccess.file_exists(p):
		return "没有高度场产物：%s" % p
	var data = load(p)
	if data == null:
		return "读不了高度场：%s" % p
	var nx: int = data.width
	var nz: int = data.depth
	var cell: float = data.cell_size
	var rect: Rect2 = data.world_rect
	var h: PackedFloat32Array = data.heights
	if h.size() != nx * nz:
		return "高度场尺寸对不上：%d != %dx%d" % [h.size(), nx, nz]
	var cx: float = 20.0
	var cz: float = -20.0
	var radius: float = 4.0
	var depth: float = 3.0
	var hit := 0
	for i in nx:
		for j in nz:
			var wx: float = rect.position.x + float(i) * cell
			var wz: float = rect.position.y + float(j) * cell
			if Vector2(wx - cx, wz - cz).length() > radius:
				continue
			var k: int = i + j * nx
			h[k] = h[k] - depth
			hit += 1
	if hit == 0:
		return "挖空的区域不在高度场里（中心 %.0f,%.0f 半径 %.0f）" % [cx, cz, radius]
	data.heights = h
	var err := ResourceSaver.save(data, p)
	if err != OK:
		return "存盘失败(err=%d)：%s" % [err, p]
	print("[map0-inject] 坑洞：%d 格下挖 %.1f m（半径 %.0f m）" % [hit, depth, radius])
	return ""


# ---------- chunkmiss：删掉一个切块场景文件 ----------

func _chunkmiss() -> String:
	var p: String = _cfg.chunk_lib_out()
	if not FileAccess.file_exists(p):
		return "没有块清单：%s" % p
	var lib = load(p)
	if lib == null or lib.chunks.is_empty():
		return "块清单是空的：%s" % p
	var picked := ""
	for c in lib.chunks:
		var d := c as Dictionary
		var n: int = d.get("bodies", 0) as int
		var q := d.get("path", "") as String
		if n > 0 and not q.is_empty() and FileAccess.file_exists(q):
			picked = q
			break
	if picked.is_empty():
		return "块清单里没有可删的块场景"
	var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(picked))
	if err != OK:
		return "删不掉 %s (err=%d)" % [picked, err]
	print("[map0-inject] 删除切块：%s" % picked)
	return ""


# ---------- 小工具 ----------

func _csv(path: String) -> Array:
	var out: Array = []
	if not FileAccess.file_exists(path):
		return out
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	var header := (f.get_line() as String).split(",")
	while not f.eof_reached():
		var line := f.get_line()
		if (line as String).is_empty():
			continue
		var cells := (line as String).split(",")
		var row: Dictionary = {}
		for i in mini(cells.size(), header.size()):
			row[header[i] as String] = cells[i]
		out.append(row)
	f.close()
	return out


func _f(d: Dictionary, key: String) -> float:
	var v: Variant = d.get(key, "")
	if v == null:
		return 0.0
	return float(v as String) if v is String else float(v)


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
