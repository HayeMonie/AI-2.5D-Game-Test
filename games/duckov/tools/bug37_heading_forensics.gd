extends Node3D
## BUG.37 用户复核取证：权威机头由 `VehicleFlight._steer_heading()` 直接读
## 当帧 `vel_h`；把同一位姿包喂给 `Vehicle.net_apply_at()` /
## `_net_puppet_tick_at()`。`--out=...before...` 注回「机头跟移动鼠标准星 +
## 旧标量速度包」复现偏差；`after` 用生产路径与 v23 yaw / vel_h 包。
##
## 用法：godot --headless --path <repo> \
##   res://games/duckov/tools/bug37_heading_forensics.tscn -- --out=<json>

const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"
const FPS := 60.0
const DT := 1.0 / FPS
const FRAMES := 180
const SEND_HZ := 20.0
const BUFFER_SEC := 0.1
const DEG := 180.0 / PI
const FLIGHT_LAYER := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")

var _out_path := ""
var _frames: Array[Dictionary] = []
var _bad := 0
var _legacy_bad := 0
var _yaw_bad := 0
var _first_divergence := -1


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out_path = ProjectSettings.globalize_path(a.substr(6))
	if _out_path == "":
		_out_path = ProjectSettings.globalize_path(
			"res://docs/04_开发报告/BUG_20261113_截图/bug37_forensics_before.json")
	DirAccess.make_dir_recursive_absolute(_out_path.get_base_dir())
	await _run()
	_write_json()
	print("[bug37-forensics] samples=%d legacy_bad=%d first_divergence=%d deviation=%d yaw_bad=%d" % [
		_frames.size(), _legacy_bad, _first_divergence, _bad, _yaw_bad])
	var phase := str(_json_phase())
	var ok := _frames.size() == FRAMES / 5 + 1 and _yaw_bad == 0
	if phase == "before":
		ok = ok and _legacy_bad > 0 and _bad > 0
	else:
		ok = ok and _legacy_bad == 0 and _bad == 0
	get_tree().quit(0 if ok else 1)


func _run() -> void:
	var authority := _spawn(Vector3(0.0, 3.0, 0.0), "AuthorityHeli")
	var client := _spawn(Vector3(0.0, 3.0, 0.0), "ClientHeli")
	authority.set_physics_process(false)
	client.set_physics_process(false)
	var last_auth_pos := authority.global_position
	var prev_client_pos := client.global_position
	var next_send := 0.0
	var phase := str(_json_phase())
	for f in FRAMES:
		var t := float(f + 1) * DT
		# 单机 / 联机共用的权威轨迹：先沿 -Z 前飞，再转向 +X，最后松杆。
		var vel := Vector2(0.0, -8.0)
		var spd := 8.0
		if f >= 90 and f < 135:
			var k := float(f - 89) / 46.0
			vel = Vector2(6.0 * k, -8.0 * (1.0 - k))
		elif f >= 135:
			vel = Vector2(6.0, 0.0)
		if f >= 150:
			vel = vel.move_toward(Vector2.ZERO, 0.12)
		spd = vel.length()
		var want_yaw := FLIGHT_LAYER._yaw_target(vel)
		if is_nan(want_yaw):
			want_yaw = float(authority._heading)
		# 鼠标光标始终偏离移动方向约 90°，并随帧移动；旧缺陷会拿它当机头。
		var aim_yaw := want_yaw + PI * 0.5 + 0.16 * sin(float(f) * 0.035)
		var cursor := Vector2(sin(aim_yaw), cos(aim_yaw))
		authority._flight["vel_h"] = vel
		# after：真实生产函数；before：注回旧的 get_aim_point() 追准星。
		FLIGHT_LAYER._steer_heading(authority, vel, true)
		if phase == "before":
			authority._heading = aim_yaw
			authority.rotation.y = aim_yaw
		elif absf(angle_difference(float(authority._heading), want_yaw)) > 0.0001:
			_yaw_bad += 1
		var yaw := float(authority._heading)
		authority._speed = spd
		authority.global_position += Vector3(vel.x, 0.0, vel.y) * DT
		# 20 Hz 权威位姿包；before 注回旧包（pos, yaw, scalar_speed），
		# after 使用 v23（pos, yaw, speed, vel_h）。
		if t + 0.0001 >= next_send:
			client.net_apply_at(authority.global_position, float(authority._heading),
				float(authority._speed), t,
				Vector2.INF if phase == "before" else
				authority._flight.get("vel_h", Vector2.ZERO))
			next_send += 1.0 / SEND_HZ
		client._net_puppet_tick_at(DT, t + BUFFER_SEC)
		var move := Vector2(authority.global_position.x - last_auth_pos.x,
			authority.global_position.z - last_auth_pos.z)
		var client_move := Vector2(client.global_position.x - prev_client_pos.x,
			client.global_position.z - prev_client_pos.z)
		var client_yaw := float(client._heading)
		var authority_yaw := float(authority._heading)
		var fwd := Vector2(sin(authority_yaw), cos(authority_yaw))
		var move_dir := move.normalized() if move.length() > 0.001 else Vector2.ZERO
		var align := move_dir.dot(fwd) if move_dir != Vector2.ZERO else 1.0
		var view_align := move_dir.dot(Vector2(sin(client_yaw), cos(client_yaw))) \
			if move_dir != Vector2.ZERO else 1.0
		# 旧插值把标量速度沿机头方向外推；侧飞时这个向量与实际位移方向分叉。
		var legacy_vel := Vector2(sin(authority_yaw), cos(authority_yaw)) \
			* float(authority._speed)
		var legacy_err := legacy_vel.distance_to(
			authority._flight.get("vel_h", Vector2.ZERO))
		if legacy_err > 0.5:
			_legacy_bad += 1
			if _first_divergence < 0:
				_first_divergence = f
		if client_move.length() > 0.0001:
			# 修复后的客户端位移必须来自权威世界向量，不能用机头方向反推。
			var predicted := Vector2(client._net_vel.x, client._net_vel.y) * DT
			if predicted.distance_to(client_move) > 0.15:
				_bad += 1
		if f % 5 == 0 or f == FRAMES - 1:
			_frames.append({
				"frame": f + 1, "t": "%.3f" % t,
				"move": _v2(move), "move_dir": _v2(move_dir),
				"vel_h": _v2(authority._flight.get("vel_h", Vector2.ZERO)),
				"net_vel_h": _v2(client._net_vel),
				"authority_yaw_rad": "%.4f" % authority_yaw,
				"authority_yaw_deg": "%.1f" % (authority_yaw * DEG),
				"velocity_yaw_deg": "%.1f" % (want_yaw * DEG),
				"mouse_aim_yaw_deg": "%.1f" % (aim_yaw * DEG),
				"client_yaw_rad": "%.4f" % client_yaw,
				"client_yaw_deg": "%.1f" % (client_yaw * DEG),
				"yaw_error_deg": "%.2f" % (absf(angle_difference(
					authority_yaw, client_yaw)) * DEG),
				"nose_move_alignment": "%.3f" % align,
				"render_move_alignment": "%.3f" % view_align,
				"legacy_velocity_error_mps": "%.3f" % legacy_err,
				"client_pos": _v3(client.global_position),
				"authority_pos": _v3(authority.global_position),
			})
		last_auth_pos = authority.global_position
		prev_client_pos = client.global_position
	authority.queue_free()
	client.queue_free()


func _spawn(pos: Vector3, node_name: String) -> Vehicle:
	var v := (load(VEHICLE_SCENE) as PackedScene).instantiate() as Vehicle
	v.name = node_name
	v.def_id = "vehicle_heli_transport"
	add_child(v)
	v.global_position = pos
	v.set_physics_process(false)
	if v._flight.is_empty():
		v._flight = {"phase": 4, "altitude": 3.0, "vario": 0.0, "spool": 4.0}
	return v


func _write_json() -> void:
	var data := {
		"bug": "BUG.37",
		"phase": _json_phase(),
		"baseline": "机头由权威 vel_h 唯一决定；鼠标光标不参与；联机客户端逐帧同源",
		"authority_heading": "VehicleFlight._steer_heading(vel_h)",
		"legacy_defect": "before 注回机头追鼠标准星 + 旧标量速度包",
		"sample_frames": _frames.size(),
		"legacy_velocity_error_samples": _legacy_bad,
		"first_legacy_velocity_divergence_frame": _first_divergence,
		"legacy_extrapolation_deviation_samples": _bad,
		"authority_yaw_vs_velocity_mismatch_samples": _yaw_bad,
		"protocol_fields_before": ["pos", "yaw", "scalar_speed"],
		"protocol_fields_after": ["pos", "yaw", "scalar_speed", "vel_h"],
		"frames": _frames,
	}
	var f := FileAccess.open(_out_path, FileAccess.WRITE)
	if f == null:
		push_error("[bug37-forensics] 写 JSON 失败 %s" % _out_path)
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	print("[bug37-forensics] json=%s" % _out_path)


func _v2(v: Vector2) -> Array:
	return [float("%.3f" % v.x), float("%.3f" % v.y)]


func _v3(v: Vector3) -> Array:
	return [float("%.3f" % v.x), float("%.3f" % v.y), float("%.3f" % v.z)]


func _json_phase() -> String:
	return "after" if _out_path.contains("after") else "before"
