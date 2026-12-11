extends Node3D
## NET-19 局末复位：服务器判胜后核心必须回到主城装置，不能永久消失。
## 独立实例没有 NetService，按单机语义只验权威复位入口。

const CORE := preload("res://games/duckov/scenes/rust_core.tscn")

var _core: RustCore = null
var _raid: RaidService = null
var _checks := 0
var _fails := 0


func _ready() -> void:
	_core = CORE.instantiate() as RustCore
	_core.name = "RustCore"
	add_child(_core)
	_core.global_position = Vector3(980.0, 0.03, -400.0)
	_raid = RaidService.new()
	_raid.name = "RaidService"
	add_child(_raid)
	await get_tree().physics_frame
	_raid.call("_scan_world")
	_check("核心已绑定", _raid.get("_core") == _core)
	_core.gm_drop(Vector3(1740.0, 0.03, -84.0))
	_check("模拟核心被送到橙区", _core.destroyed and _core.carrier == null)
	_check("判胜入口生效", _raid.resolve(FactionDefs.ENEMY) and _raid.resolved)
	_raid.reset_round("probe")
	_check("复位入口开新局", not _raid.resolved and _raid.winner == "")
	_check("核心收回主城装置", not _core.destroyed and _core.carrier == null)
	_check("核心回到原位",
		_core.global_position.distance_to(Vector3(980.0, 0.03, -400.0)) < 0.5,
		str(_core.global_position))
	_check("核心满血", _core.hp > 0.0 and absf(_core.hp - _core.max_hp) < 0.5,
		"%.1f / %.1f" % [_core.hp, _core.max_hp])
	# 网页 GM 的 raid.reset 走同一个权威复位入口，也是线上卡住局的应急按钮。
	var gm := ServerGm.new()
	var cfg := GmConfig.new()
	cfg.enabled = true
	gm.config = cfg
	add_child(gm)
	_core.gm_drop(Vector3(1740.0, 0.03, -84.0))
	_raid.resolve(FactionDefs.ALLY)
	var web := gm.execute_as("raid.reset", {}, "127.0.0.1", "owner")
	_check("GM raid.reset 可复位", bool(web.get("ok", false))
		and not _raid.resolved and not _core.destroyed,
		str(web))
	print("[raid-reset] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(what: String, ok: bool, extra := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[raid-reset] %s %s %s" % ["PASS" if ok else "FAIL", what, extra])
