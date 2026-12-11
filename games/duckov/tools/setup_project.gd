extends SceneTree
# One-off project setup: register input actions and set the main scene.
# Usage: godot --headless --path <proj> --script res://games/duckov/tools/setup_project.gd

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const ACTIONS := {
	"move_forward": [KEY_W, KEY_UP],
	"move_back": [KEY_S, KEY_DOWN],
	"move_left": [KEY_A, KEY_LEFT],
	"move_right": [KEY_D, KEY_RIGHT],
	"dodge": [KEY_SPACE],
}


func _initialize() -> void:
	for action in ACTIONS:
		var keys: Array = ACTIONS[action]
		var events: Array[InputEvent] = []
		for k in keys:
			var key: int = k as int
			var ev := InputEventKey.new()
			ev.keycode = key
			ev.physical_keycode = key
			events.append(ev)
		ProjectSettings.set_setting("input/" + action, {
			"deadzone": 0.2,
			"events": events,
		})
		print("input/%s -> %d keys" % [action, events.size()])
	ProjectSettings.set_setting("application/run/main_scene", MAIN_SCENE)
	var err := ProjectSettings.save()
	print("ProjectSettings.save() err=%d" % err)
	quit(0 if err == OK else 1)
