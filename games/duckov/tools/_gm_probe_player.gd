extends SceneTree


func _initialize() -> void:
	var s := load("res://games/duckov/scripts/player.gd")
	print("[gm-probe-player] %s" % str(s))
	quit(0)
