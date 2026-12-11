class_name BattleTestRules
extends RefCounted
## 战斗测试场专用开关。只在测试场里改，退出场景时恢复默认。

static var player_damage_enabled := true


static func set_player_damage_enabled(on: bool) -> void:
	player_damage_enabled = on

