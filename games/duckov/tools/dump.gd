extends SceneTree
# Always terminates: prints load diagnostics for the duck model, then quits.
# Usage: godot --headless --path <proj> --script res://games/duckov/tools/dump.gd

const MODEL := "res://games/duckov/art/character/DuckV2_2.fbx"
const SCN := "res://.godot/imported/DuckV2_2.fbx-b46a3fadeb630e75983347180909aaa3.scn"
const OUT := "res://_dump.txt"


func _initialize() -> void:
	var res: Resource = ResourceLoader.load(MODEL, "PackedScene")
	print("[dump] fbx->null=", res == null, " type=", res.get_class() if res != null else "-")
	var direct: Resource = ResourceLoader.load(SCN, "PackedScene")
	print("[dump] scn->null=", direct == null)
	var lines: PackedStringArray = []
	if res != null:
		var inst: Node = (res as PackedScene).instantiate()
		if inst != null:
			root.add_child(inst)
			_walk(inst, 0, lines)
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(lines))
		f.close()
	quit(0)


func _walk(n: Node, depth: int, lines: PackedStringArray) -> void:
	var n3 := n as Node3D
	var xtra := ""
	if n3 != null:
		xtra = " origin=%s" % str(n3.transform.origin)
	lines.append("%s%s (%s)%s" % ["  ".repeat(depth), n.name, n.get_class(), xtra])
	if depth >= 3:
		return
	for c in n.get_children():
		_walk(c, depth + 1, lines)
