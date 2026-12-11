extends Node3D
## S-53 里程碑自检：真实打穿主城核心，看天气服务是不是立刻进了 Storm_I。
##
## 为什么单开一条：gm_test 那条"核心掉落直接进风暴一阶"走的是 GM 按钮
## （`WeatherService.notify_core_dropped()`），只证明服务本身对；这条走的是
## 真路径 —— `rust_core.hurt()` 打穿血量 -> `_destroy()` -> `core_destroyed`
## -> 装配层连线 -> 强制 Storm_I。少跑这条，"接线断了但面板照样绿"看不出来。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/s53_core_storm_smoke.tscn
## 退出码 0 = 通过。

const MAIN := "res://games/duckov/scenes/main.tscn"

var _frames := 0
var _done := false


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	# main 要几帧才把核心摆出来（headless 下物理帧与 _process 不同步）
	if _frames < 20:
		return
	var ws := WeatherService.of(get_tree())
	var core := RustCore.first()
	if ws == null or core == null:
		if _frames > 400:
			print("[s53] 超时：天气服务=%s 核心=%s" % [str(ws), str(core)])
			_done = true
			get_tree().quit(1)
		return
	ws.set_storm_stage(0)
	print("[s53] 打之前 阶=%d 天气=%s" % [ws.storm_stage(), ws.current_weather()])
	var info := DamageInfo.new()
	info.damage_value = 1000000.0
	info.damage_type = DamageInfo.DamageType.REAL
	info.ignore_armor = true
	info.hit_part = DamageInfo.HitPart.BODY
	core.hurt(info)
	var ok := ws.storm_stage() == 1 and ws.current_weather() == "storm_i" and core.destroyed
	print("[s53] 打之后 阶=%d 天气=%s 核心被拆=%s" % [
		ws.storm_stage(), ws.current_weather(), str(core.destroyed)])
	print("[s53] result: %s" % ("PASS" if ok else "FAIL"))
	_done = true
	get_tree().quit(0 if ok else 1)
