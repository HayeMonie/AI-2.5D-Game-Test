extends SceneTree
## 相邻格落差的统计，用来判断"某处有 5 m 台阶"到底是新毛病还是这套烘焙一直就有的样子。
## 用法: godot --headless --path <proj> --script res://games/duckov/tools/_terrain_step_stat.gd
const OLD_RES := "res://games/duckov/data/terrain_height.res"
const NEW_RES := "res://games/duckov/data/terrain_height_world.res"


func _initialize() -> void:
	_stat("旧（单图 desert）", OLD_RES)
	_stat("新（拼接世界）", NEW_RES)
	quit(0)


func _stat(tag: String, path: String) -> void:
	var data = load(path)
	if data == null:
		print("[step] %s 读不到 %s" % [tag, path])
		return
	var nx: int = data.width
	var nz: int = data.depth
	var h: PackedFloat32Array = data.heights
	var cell: float = data.cell_size
	var n: int = nx * nz
	var over15 := 0
	var over30 := 0
	var over50 := 0
	var worst := 0.0
	var total := 0
	for j in nz:
		for i in nx:
			var c: float = h[i + j * nx]
			if not is_finite(c):
				continue
			for d in [Vector2i(1, 0), Vector2i(0, 1)]:
				var ai: int = i + d.x
				var aj: int = j + d.y
				if ai >= nx or aj >= nz:
					continue
				var nn: float = h[ai + aj * nx]
				if not is_finite(nn):
					continue
				total += 1
				var df: float = absf(nn - c)
				worst = maxf(worst, df)
				if df > 1.5:
					over15 += 1
				if df > 3.0:
					over30 += 1
				if df > 5.0:
					over50 += 1
	print("[step] %s：%dx%d 格距 %.1f，相邻边 %d 条" % [tag, nx, nz, cell, total])
	print("[step]   最大 %.2f m；>1.5 m %d 条 (%.3f%%)；>3 m %d 条 (%.3f%%)；>5 m %d 条 (%.4f%%)" % [
		worst, over15, 100.0 * float(over15) / float(total),
		over30, 100.0 * float(over30) / float(total),
		over50, 100.0 * float(over50) / float(total)])
