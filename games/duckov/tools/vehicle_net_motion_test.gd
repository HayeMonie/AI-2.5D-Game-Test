extends Node
## 回归：恒速网络采样不能被两包之间的外推吞掉。

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	var vehicle := Vehicle.new()
	add_child(vehicle)
	vehicle.set_physics_process(false)
	vehicle.net_apply(Vector3.ZERO, 0.0, 10.0)
	for i in range(1, 7):
		vehicle._net_stamp_ms = Time.get_ticks_msec() - 100
		vehicle.net_apply(Vector3(float(i), 0.0, 0.0), 0.0, 10.0)
		if absf(vehicle._net_vel.x - 10.0) > 0.2:
			push_error("恒速采样速度波动: %s" % vehicle._net_vel)
			get_tree().quit(1)
			return
		vehicle._net_puppet_tick(0.1)
	vehicle._net_puppet_tick(1.0)
	var stopped_target := vehicle._net_target_pos
	vehicle._net_puppet_tick(1.0)
	if not vehicle._net_target_pos.is_equal_approx(stopped_target):
		push_error("断包后仍在无限预测")
		get_tree().quit(1)
		return
	print("[vehicle_net_motion] PASS: steady samples and bounded prediction")
	vehicle.queue_free()
	get_tree().quit(0)
