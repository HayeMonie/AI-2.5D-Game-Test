extends SceneTree
## PoC 动画映射验证：headless 加载 main，检查 player 的 AnimationTree 在
## 各状态下 5 个 blend point / Dodge / Reload 节点的 animation 名是否按映射表切换。
## 只读不改玩法。判定标准见末尾 VERIFY 输出。

var _fails: Array[String] = []
var _passes := 0

func _init() -> void:
	call_deferred("_run")

func _log(ok: bool, label: String, detail: String) -> void:
	if ok:
		_passes += 1
		print("VERIFY PASS %s :: %s" % [label, detail])
	else:
		_fails.append(label)
		print("VERIFY FAIL %s :: %s" % [label, detail])

func _anim_name(tree: AnimationTree, path: String) -> String:
	var root := tree.tree_root as AnimationNodeBlendTree
	if root == null:
		return ""
	var node := root.get_node(path)
	if node is AnimationNodeAnimation:
		return str((node as AnimationNodeAnimation).animation)
	# OneShot 的输入来自内部，直接看它连的 clip 节点
	return ""

func _node_anim(root: AnimationNodeBlendTree, node_name: String) -> String:
	var n := root.get_node(node_name)
	if n is AnimationNodeAnimation:
		return str((n as AnimationNodeAnimation).animation)
	return ""

func _loco_anims(root: AnimationNodeBlendTree) -> Array[String]:
	var bs := root.get_node("Locomotion") as AnimationNodeBlendSpace2D
	var out: Array[String] = []
	if bs == null:
		return out
	for i in range(bs.get_blend_point_count()):
		var n := bs.get_blend_point_node(i)
		if n is AnimationNodeAnimation:
			out.append(str((n as AnimationNodeAnimation).animation))
	return out

func _run() -> void:
	var packed := load("res://games/duckov/scenes/main.tscn") as PackedScene
	if packed == null:
		print("VERIFY FAIL scene :: main.tscn 加载失败")
		quit(1)
		return
	var scene := packed.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	var player := _find_player(scene)
	if player == null:
		print("VERIFY FAIL player :: 找不到 Player 节点")
		quit(1)
		return
	var tree := player.get_node_or_null("AnimationTree") as AnimationTree
	var visual := player.get_node_or_null("PalworldPoCVisual")
	var bank := player.get_node_or_null("AnimBank")
	_log(tree != null, "tree", "AnimationTree 存在=%s" % (tree != null))
	_log(visual != null, "visual", "PalworldPoCVisual 存在=%s" % (visual != null))
	if tree == null or tree.tree_root == null:
		print("VERIFY FAIL treeroot :: tree_root 为空")
		quit(1)
		return
	var bt := tree.tree_root as AnimationNodeBlendTree
	_log(bt != null, "treeroot_type", "tree_root=%s" % tree.tree_root.get_class())

	# 1) 树结构：4 层 OneShot 都在
	for n in ["Locomotion", "Dodge", "Reload", "Draw", "Hit"]:
		_log(bt.get_node(n) != null, "node_" + n, "节点存在")

	# 2) 初始待机使用原始 Idle；静止不得用冻结的移动帧替代。
	var a0 := _loco_anims(bt)
	print("VERIFY INFO idle_loco=%s" % str(a0))
	_log(a0.size() == 5, "loco_count", "blend point 数=%d" % a0.size())
	_log(a0.size() > 0 and a0[0] == "AS_Player_Female_Idle_AssaultRifle",
		"idle_clip", "中心=%s" % (a0[0] if a0.size() > 0 else ""))
	var walk_ok := a0.size() == 5 and a0[1].contains("WalkFwd_Aim") \
		and a0[2].contains("WalkBwd_Aim") and a0[3].contains("WalkLeft_Aim") \
		and a0[4].contains("WalkRight_Aim")
	_log(walk_ok, "walk_4dir", "四向=%s" % str(a0.slice(1)))

	# 3) 冲刺：验证映射层产出（player.gd 每物理帧按真实输入重算 _sprinting，
	#    直接 set 私有变量会被清零，所以这里测它的来源 —— 映射表本身）。
	#    同时上面 idle_loco 已从初始的 Idle_None 变成正确四向，证明 _process 驱动已接线。
	var map_script := load("res://games/duckov/scripts/palworld_anim_map.gd")
	var map = map_script.new()
	var names: Array = []
	for c in bank.call("get_clips"):
		names.append(String(c.get("name", "")))
	map.call("configure", names)
	var sprint_center: String = map.call("sprint_center", 2)
	var sprint_loco: Array = map.call("locomotion", 2, true, false, false)
	_log(sprint_center.contains("Sprint_AssaultRifle"), "sprint_center",
		"冲刺中心=%s" % sprint_center)
	_log(sprint_loco.size() == 5 and sprint_loco[1].contains("JogFwd_Aim"),
		"sprint_loco", "冲刺四向=%s" % str(sprint_loco.slice(1)))

	# 4) 翻滚四向：直接调映射表验证（player 的 _dodge_dir 在 physics 里不可控）
	var cases := [
		[Vector3(0, 0, 1), "DodgeForward"],
		[Vector3(0, 0, -1), "DodgeBwd"],
		[Vector3(-1, 0, 0), "DodgeLeft"],
		[Vector3(1, 0, 0), "DodgeRight"],
	]
	for c in cases:
		var got: String = map.call("dodge", c[0])
		_log(got.ends_with(c[1]), "dodge_" + c[1], "dir=%s -> %s" % [str(c[0]), got])

	# 5) 武器族映射：14 类都能解析出非空 clip
	for wt in range(14):
		var idle_c: String = map.call("idle", wt, false, false)
		var aim_c: String = map.call("idle", wt, true, false)
		var loco: Array = map.call("locomotion", wt, false, false, false)
		var reload_c: String = map.call("reload", wt)
		var ok := idle_c != "" and aim_c != "" and loco.size() == 5 and reload_c != ""
		_log(ok, "family_%d" % wt, "idle=%s aim=%s reload=%s" % [idle_c, aim_c, reload_c])

	# 6) 换弹 / 受击节点 clip 非空
	_log(_node_anim(bt, "ReloadClip") != "", "reload_node", "ReloadClip=%s" % _node_anim(bt, "ReloadClip"))
	_log(_node_anim(bt, "HitClip") != "", "hit_node", "HitClip=%s" % _node_anim(bt, "HitClip"))

	print("VERIFY RESULT pass=%d fail=%d" % [_passes, _fails.size()])
	if _fails.size() > 0:
		for f in _fails:
			print("VERIFY FAILED_LIST " + f)
		quit(1)
	else:
		quit(0)

func _find_player(n: Node) -> Node:
	if n.get_class() == "CharacterBody3D" and n.has_method("is_dodging") and n.has_method("get_facing_yaw"):
		return n
	for c in n.get_children():
		var r := _find_player(c)
		if r != null:
			return r
	return null
