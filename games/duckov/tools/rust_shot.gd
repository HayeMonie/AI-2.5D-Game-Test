extends Node3D
## 锈潮出图：把主场景渲进离屏 SubViewport，拍几张"三类单位真的在地图里"的图。
## 场景直接用 main.tscn —— 它自带 `RustField` 节点，一开机就把种群摆好了；
## enemy_test.tscn 只是同一场布场上再叠一块面板，出图用不着。
##   _rust_spawn.png  - 出生点的默认镜头
##   _rust_top.png    - 160 m 俯视：看得见外圈那一整圈锈潮
##   _rust_alarm.png  - 在出生点开一枪（步枪 150 m）之后：蜂群汇聚、屠夫追击
##   _rust_swarm/gnawer/butcher.png - 三类单位各来一张特写
##   _rust_husk.png                 - 第四类（锈行者）特写
## 用法: godot --path <proj> --rendering-driver d3d12 --resolution 1280x720 \
##            res://games/duckov/tools/rust_shot.tscn

const TEST_SCENE := "res://games/duckov/scenes/main.tscn"
const WARMUP := 150
const SIZE := Vector2i(1280, 720)
## 俯视高度：外圈摆在 40~64 m，太高就只剩点了
const TOP_HEIGHT := 150.0

var _frames := 0
var _done := false
var _vp: SubViewport = null
var _game: Node = null
var _lines: Array[String] = []


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(TEST_SCENE) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done:
		return
	_done = true
	_report()
	await _two_frames()
	_save("res://games/duckov/tools/_rust_spawn.png")
	var player := _game.find_child("Player", true, false) as Node3D
	var cam := _game.find_child("Camera3D", true, false) as Camera3D
	if player == null or cam == null:
		get_tree().quit(1)
		return
	cam.set_process(false)
	cam.far = 3000.0
	cam.global_position = player.global_position + Vector3(0.0, TOP_HEIGHT, 0.0)
	cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	await _two_frames()
	_save("res://games/duckov/tools/_rust_top.png")
	# 在出生点开一枪：步枪 150 m 半径，外圈那一整圈都听得到 —— 这是"开一枪 = 一组坐标"
	# 在真地图上的演示。蜂群会汇聚，屠夫（26.7 分 ≥ 锁定线 20）也会追过来。
	_lines.append("  --- 在出生点开一枪之后 ---")
	NoiseBus.emit("rifle", player.global_position, "rust-shot")
	for _i in 260:
		await RenderingServer.frame_post_draw
	_report()
	await _two_frames()
	_save("res://games/duckov/tools/_rust_alarm.png")
	await _close_up(cam, "Swarm", "res://games/duckov/tools/_rust_swarm.png", 7.0)
	await _close_up(cam, "Gnawer", "res://games/duckov/tools/_rust_gnawer.png", 9.0)
	await _close_up(cam, "Butcher", "res://games/duckov/tools/_rust_butcher.png", 11.0)
	await _close_up(cam, "Husk", "res://games/duckov/tools/_rust_husk.png", 5.0)
	# 血条：大单位常亮，蜂群个体是"挨打才亮"，所以先各打一下再拍
	_hurt("Butcher", 0.45)
	_hurt("Gnawer", 0.45)
	_hurt("Husk", 0.45)
	_hurt_swarm_unit(5.0)
	await _two_frames()
	await _close_up(cam, "Swarm", "res://games/duckov/tools/_rust_swarm_hurt.png", 3.0)
	await _close_up(cam, "Butcher", "res://games/duckov/tools/_rust_butcher_hurt.png", 9.0)
	for l in _lines:
		print(l)
	get_tree().quit(0)


## 打大单位一下：按最大血量的比例扣，血条能看出明显变化
func _hurt(cls: String, frac: float) -> void:
	var t := _find_unit(cls)
	if t == null:
		return
	var info := DamageInfo.new()
	info.damage_value = maxf(float(t.get("max_hp")) * frac, 1.0)
	t.hurt(info)


## 打蜂群里的一只：个体是独立单位，血条在它自己头上，不在簇脑上
func _hurt_swarm_unit(dmg: float) -> void:
	for n in _descendants(_game):
		if n is SwarmUnit:
			var info := DamageInfo.new()
			info.damage_value = dmg
			n.hurt(info)
			_lines.append("  打了一下 %s：%s" % [(n as Node).name, (n as SwarmUnit).debug_line()])
			return


## 逐个单位报一次：位置、状态、簇里还剩几只
func _report() -> void:
	var player := _game.find_child("Player", true, false) as Node3D
	for n in _descendants(_game):
		var u := n as RustUnit
		if u == null:
			continue
		var d := -1.0
		if player != null:
			d = Vector2(u.global_position.x - player.global_position.x,
				u.global_position.z - player.global_position.z).length()
		var what := "单位"
		if n is Swarm:
			what = (n as Swarm).debug_line()
		elif n is Gnawer:
			what = (n as Gnawer).debug_line()
		elif n is Butcher:
			what = (n as Butcher).debug_line()
		elif n is Husk:
			what = (n as Husk).debug_line()
		_lines.append("  %-34s 离出生点 %.1f m  y=%.2f" % [what, d, u.global_position.y])
	_lines.append("  POI 数=%d 累计发声=%d" % [NoiseBus.size(), NoiseBus.total_emitted()])


func _close_up(cam: Camera3D, cls: String, path: String, dist: float) -> void:
	var target := _find_unit(cls)
	if target == null:
		print("[rust-shot] 没找到 %s，跳过 %s" % [cls, path])
		return
	var c := target.global_position + Vector3(0.0, 1.0, 0.0)
	cam.global_position = c + Vector3(0.75, 0.62, 0.75).normalized() * dist
	cam.look_at(c, Vector3.UP)
	await _two_frames()
	_save(path)


func _find_unit(cls: String) -> Node3D:
	for n in _descendants(_game):
		if n.get_class() == cls:
			return n as Node3D
		# 脚本类在 get_class() 里报的是基类，所以再按 is 判一次
		if cls == "Swarm" and n is Swarm:
			return n as Node3D
		if cls == "Gnawer" and n is Gnawer:
			return n as Node3D
		if cls == "Butcher" and n is Butcher:
			return n as Node3D
		if cls == "Husk" and n is Husk:
			return n as Node3D
	return null


## 深度优先遍历：敌人现在是 main 实例的子节点，不再是主场景的直接子节点
func _descendants(root: Node) -> Array[Node]:
	var out: Array[Node] = []
	_collect(root, out)
	return out


func _collect(n: Node, out: Array[Node]) -> void:
	for c in n.get_children():
		out.append(c)
		_collect(c, out)


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[rust-shot] %s err=%d" % [path, img.save_png(path)])
