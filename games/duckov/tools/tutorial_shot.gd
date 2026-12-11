extends Node
## 教学截图台（TUT.7 验收辅助）：不进完整对局，摆一块背景 + 强制启动教学，
## 供 run_scene capture 出图。tutorial_shot.tscn = 步骤横幅；
## tutorial_shot_help.tscn = P 键教学手册首页。

var _mgr: TutorialManager = null
var _help_mode := false


func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.13, 0.16, 0.12)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	# 摆三个"分区色块 + 一个准星点"，让高亮框和箭头有东西可指
	for i in 3:
		var c := ColorRect.new()
		c.color = [Color(0.3, 0.5, 0.3), Color(0.5, 0.45, 0.25),
			Color(0.4, 0.3, 0.3)][i]
		c.position = Vector2(140.0 + i * 380.0, 180.0)
		c.size = Vector2(280.0, 320.0)
		add_child(c)
	_mgr = TutorialManager.new()
	add_child(_mgr)
	_mgr.setup(null, true)
	if _help_mode:
		_mgr._help.open("quick_start", true)
		_mgr._refresh_ui()


func _init(help_mode := false) -> void:
	_help_mode = help_mode
