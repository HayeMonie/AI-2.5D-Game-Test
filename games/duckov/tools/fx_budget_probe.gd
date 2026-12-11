extends Node3D
## 特效预算探针（headless，可进 CI）。
##
## 按 100 发/秒 朝一面金属墙倾泻 3 秒（远超 20 人局的实际峰值），然后检查：
##   1. 弹孔数不超过当前画质档的上限
##   2. 同时在跑的特效节点数不超过预算
##   3. 停火之后子弹与特效都能自己清干净（不漏节点）
##
## 用法：godot --headless --fixed-fps 60 --path <proj> \
##         res://games/duckov/tools/fx_budget_probe.tscn
## 关键行：`[fx-budget] 断言=N 失败=0`

const BULLET_SCENE := "res://games/duckov/scenes/bullet.tscn"
const FIRE_RATE := 100.0
const FIRE_SECONDS := 3.0
const WALL_Z := 15.0
## 最坏情况下同时在跑的特效节点上限（每发最多 1 闪 + 1 环 + 6 火星 + 1 烟 + 1 光）
const MAX_LIVE_VFX := 300

var _build: GunBuild = null
var _spawn_acc := 0.0
var _elapsed := 0.0
var _firing := true
var _quiet_time := 0.0
var _peak_bullets := 0
var _peak_vfx := 0
var _spawned := 0
var _checks: Array[String] = []
var _fails := 0


func _ready() -> void:
	WeaponRegistry.ensure_loaded()
	var data := WeaponRegistry.weapon_by_id("m4")
	_build = WeaponRegistry.build_weapon(data)
	_add_wall()
	print("[fx-budget] tier=%s 起测：%.0f 发/秒 × %.0f 秒" % [
		FxLib.quality(), FIRE_RATE, FIRE_SECONDS])


func _add_wall() -> void:
	var body := StaticBody3D.new()
	body.position = Vector3(0.0, 3.0, WALL_Z)
	body.set_meta(&"material", "metal")
	add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 6.0, 0.5)
	shape.shape = box
	body.add_child(shape)
	var floor_body := StaticBody3D.new()
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	floor_body.set_meta(&"material", "stone")
	add_child(floor_body)
	var fs := CollisionShape3D.new()
	var fb := BoxShape3D.new()
	fb.size = Vector3(80.0, 1.0, 60.0)
	fs.shape = fb
	floor_body.add_child(fs)


func _process(delta: float) -> void:
	if _build == null:
		return
	if _firing:
		_elapsed += delta
		_spawn_acc += delta * FIRE_RATE
		while _spawn_acc >= 1.0:
			_spawn_acc -= 1.0
			_spawn_one()
		_peak_bullets = maxi(_peak_bullets, get_tree().get_nodes_in_group("bullets").size())
		_peak_vfx = maxi(_peak_vfx, get_tree().get_nodes_in_group("vfx").size())
		if _elapsed >= FIRE_SECONDS:
			_firing = false
			print("[fx-budget] 停火：共 %d 发，峰值子弹 %d，峰值特效 %d" % [
				_spawned, _peak_bullets, _peak_vfx])
		return
	_quiet_time += delta
	if _quiet_time < 2.0:
		return
	_judge()


func _spawn_one() -> void:
	var b := (load(BULLET_SCENE) as PackedScene).instantiate() as Bullet
	add_child(b)
	var origin := Vector3(FxLib.randf_range(-3.0, 3.0), 1.3, 0.0)
	b.global_position = origin
	var aim := Vector3(origin.x * 0.5, 1.6, WALL_Z)
	b.launch((aim - origin).normalized(), _build, null)
	_spawned += 1


func _judge() -> void:
	var bullets := get_tree().get_nodes_in_group("bullets").size()
	var vfx := get_tree().get_nodes_in_group("vfx").size()
	var decals := FxLib.decal_stats()
	var decal_count := int(decals["count"])
	var cap := int(decals["cap"])
	_check("停火 2 秒后子弹清空（剩 %d）" % bullets, bullets == 0)
	# 弹孔寿命 12 s，停火 2 秒时本来就还在；这里只要求"瞬态特效"清干净
	_check("停火 2 秒后瞬态特效清空（vfx=%d，其中弹孔 %d）" % [vfx, decal_count],
		vfx <= decal_count)
	_check("弹孔数 %d ≤ 上限 %d" % [decal_count, cap], decal_count <= cap)
	_check("弹孔上限生效（cap=%d）" % cap, cap == int(FxLib.param("decal_max", 0)))
	_check("峰值特效 %d ≤ 预算 %d" % [_peak_vfx, MAX_LIVE_VFX], _peak_vfx <= MAX_LIVE_VFX)
	print("[fx-budget] 断言=%d 失败=%d" % [_checks.size(), _fails])
	print("[fx-budget] spawned=%d peak_bullets=%d peak_vfx=%d" % [
		_spawned, _peak_bullets, _peak_vfx])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(what: String, ok: bool) -> void:
	_checks.append(what)
	if not ok:
		_fails += 1
	print("[fx-budget] %s %s" % ["PASS" if ok else "FAIL", what])
