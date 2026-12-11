extends SceneTree
## MAP.0 诊断：两份地形高度场逐格对拍（重跑烘焙后确认产物可复现）。
##
## 用法：
##   godot --headless --path . --script res://games/duckov/tools/_map0_hcmp.gd -- \
##         --a res://games/duckov/data/levels/level10_terrain_height.res \
##         --b res://tools/_out/_map0_bak/level10_terrain_height.bak.res
##
## 打印 [hcmp] 一行，几何一致退出 0，否则 1。

const EPS := 1e-4


func _init() -> void:
	var pa := _arg("--a", "")
	var pb := _arg("--b", "")
	if pa.is_empty() or pb.is_empty():
		print("[hcmp] 用法：--a <res> --b <res>")
		quit(2)
		return
	if not FileAccess.file_exists(pa) or not FileAccess.file_exists(pb):
		print("[hcmp] 文件不存在：%s / %s" % [pa, pb])
		quit(2)
		return
	var a := load(pa) as TerrainHeight
	var b := load(pb) as TerrainHeight
	if a == null or b == null:
		print("[hcmp] 不是 TerrainHeight：%s / %s" % [pa, pb])
		quit(2)
		return
	var same_meta: bool = (a.world_rect == b.world_rect and a.cell_size == b.cell_size
		and a.width == b.width and a.depth == b.depth)
	var n: int = mini(a.heights.size(), b.heights.size())
	var diff_n := 0
	var max_d := 0.0
	var sum_a := 0.0
	var sum_b := 0.0
	for i in n:
		var va: float = a.heights[i]
		var vb: float = b.heights[i]
		sum_a += va
		sum_b += vb
		var d: float = absf(va - vb)
		if d > EPS:
			diff_n += 1
			max_d = maxf(max_d, d)
	var same: bool = same_meta and a.heights.size() == b.heights.size() and diff_n == 0
	print("[hcmp] a=%s b=%s 格=%d/%d 元信息=%s 不同格=%d 最大差=%.6f sum_a=%.3f sum_b=%.3f → %s" % [
		pa.get_file(), pb.get_file(), a.heights.size(), b.heights.size(),
		"同" if same_meta else "异", diff_n, max_d, sum_a, sum_b,
		"HEIGHT SAME" if same else "HEIGHT DIFF"])
	quit(0 if same else 1)


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
