extends Node
## 正式主场景的倒地实拍：等 Main 完成本机玩家初始化后直接切倒地态，
## 用来核对真实相机、地形、HUD 与倒地模型的组合表现。

const MAIN_SCENE := preload("res://games/duckov/scenes/main.tscn")


func _ready() -> void:
	var main := MAIN_SCENE.instantiate()
	add_child(main)
	var player: Player = null
	for _i in 240:
		await get_tree().process_frame
		var net := main.get_node_or_null("NetService") as NetService
		if net != null:
			player = net.local_player()
		if player != null:
			break
	if player == null:
		push_error("[rescue-live-shot] 没等到本机玩家")
		return
	for _i in 20:
		await get_tree().process_frame
	# 出生点位于安全区，伤害会被规则挡掉；截图工具直接切倒地状态。
	player.get_attributes().health.set_downed(true)
	player.get_medical_state().enter_downed()
	print("[rescue-live-shot] downed=%s pos=%s" % [
		str(player.is_downed()), str(player.global_position)])
