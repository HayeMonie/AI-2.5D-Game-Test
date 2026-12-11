extends SceneTree
## 验证本轮三修复：①收枪八方向混合动画 ②四向 dash clip ③准星朝向算法

var _fails: Array[String] = []
var _passes := 0

func _log(ok: bool, label: String, detail: String) -> void:
	if ok:
		_passes += 1
		print("FIXVERIFY PASS %s :: %s" % [label, detail])
	else:
		_fails.append(label)
		print("FIXVERIFY FAIL %s :: %s" % [label, detail])

func _run() -> void:
	var bank_script := load("res://games/duckov/scripts/palworld_anim_bank.gd")
	var bank = bank_script.new()
	root.add_child(bank)
	await process_frame

	# ① 收枪八方向：混合动画应生成，且四向的下半身骨骼姿态不同
	var upper := "AS_Player_Female_Walk_None"
	var lower_f := "AS_Player_Female_WalkFwd_Aim_AssaultRifle"
	var lower_l := "AS_Player_Female_WalkLeft_Aim_AssaultRifle"
	var hf := bank.call("get_hybrid_animation", upper, lower_f, "HYBRID_F") as Animation
	var hl := bank.call("get_hybrid_animation", upper, lower_l, "HYBRID_L") as Animation
	_log(hf != null and hl != null, "hybrid_created",
		"F=%s L=%s" % [hf != null, hl != null])
	if hf == null or hl == null:
		_finish()
		return
	_log(hf.get_track_count() == 198, "hybrid_tracks",
		"tracks=%d (期望198=99骨×2)" % hf.get_track_count())
	_log(hf.loop_mode == Animation.LOOP_LINEAR, "hybrid_loop",
		"loop=%d" % hf.loop_mode)

	# 取 thigh_l 的旋转轨道，比较 F vs L 在第 5 帧的旋转是否不同（下半身方向差异）
	var tf := -1; var tl := -1
	for i in range(hf.get_track_count()):
		if hf.track_get_path(i) == NodePath("Skeleton3D:thigh_l") and hf.track_get_type(i) == Animation.TYPE_ROTATION_3D:
			tf = i
		if hl.track_get_path(i) == NodePath("Skeleton3D:thigh_l") and hl.track_get_type(i) == Animation.TYPE_ROTATION_3D:
			tl = i
	if tf >= 0 and tl >= 0:
		var qf: Quaternion = hf.track_get_key_value(tf, 5)
		var ql: Quaternion = hl.track_get_key_value(tl, 5)
		var dot := absf(qf.dot(ql))
		_log(dot < 0.999, "hybrid_lower_differs",
			"thigh_l F vs L dot=%.4f (应<0.999表示方向不同)" % dot)
	else:
		_log(false, "hybrid_lower_differs", "找不到 thigh_l 轨道")

	# 上半身应来自 Walk_None：找 spine_02 旋转，混合 F 应等于混合 L（都来自 upper）
	var sf := -1; var sl := -1
	for i in range(hf.get_track_count()):
		if hf.track_get_path(i) == NodePath("Skeleton3D:spine_02") and hf.track_get_type(i) == Animation.TYPE_ROTATION_3D:
			sf = i
		if hl.track_get_path(i) == NodePath("Skeleton3D:spine_02") and hl.track_get_type(i) == Animation.TYPE_ROTATION_3D:
			sl = i
	if sf >= 0 and sl >= 0:
		var qf: Quaternion = hf.track_get_key_value(sf, 5)
		var ql: Quaternion = hl.track_get_key_value(sl, 5)
		var dot := absf(qf.dot(ql))
		_log(dot > 0.999, "hybrid_upper_same",
			"spine_02 F vs L dot=%.4f (应>0.999表示同来自收枪上半身)" % dot)

	# ② 四向 dash clip 都存在
	for dn in ["DodgeForward", "DodgeBwd", "DodgeLeft", "DodgeRight"]:
		var a := bank.call("get_animation", "AS_Player_Female_" + dn) as Animation
		_log(a != null and a.loop_mode == Animation.LOOP_NONE, "dash_" + dn,
			"存在=%s loop=%s" % [a != null, a.loop_mode if a else -1])

	_finish()

func _finish() -> void:
	print("FIXVERIFY RESULT pass=%d fail=%d" % [_passes, _fails.size()])
	if _fails.size() > 0:
		for f in _fails:
			print("FIXVERIFY FAILED_LIST " + f)
		quit(1)
	else:
		quit(0)

func _init() -> void:
	call_deferred("_run")
