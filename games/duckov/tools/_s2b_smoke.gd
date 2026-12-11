extends SceneTree
## 一次性接线检查：main.tscn 里的 RustFogDriver 有没有把 RustWire 也配起来、
## 地表装饰层在不在、雾心处的载具极速掉没掉。rust_test 里是手动 configure 的，
## 那条"驱动节点 → 网格"的线只有在这儿才验得到。

const MAIN := "res://games/duckov/scenes/main.tscn"


func _initialize() -> void:
	var root := (load(MAIN) as PackedScene).instantiate()
	get_root().add_child(root)
	# 雾毯是惰性建的：要等 RustFogDriver._ready 配好雾，再跑起一帧 _process。
	# 注意 SceneTree 的 process_frame 信号是**在节点 _process 之前**发的，
	# 只 await 一次会读到还没建的雾毯（假阴性），所以固定多等几帧。
	for _f in 5:
		await process_frame
	var drv := root.find_child("RustFogDriver", true, false)
	var scatter := root.find_child("Scatter", true, false)
	var view := root.find_child("RustFogView", true, false) as RustFogView
	print("[s2b-smoke] 驱动节点=%s  地表装饰层=%s" % [
		"有" if drv != null else "缺", "有" if scatter != null else "缺"])
	# 草网格是**盖住**雾范围，不是等于：格距 8 m 除不尽 900 m，会向上取整多铺一格
	print("[s2b-smoke] 雾范围=%s  草网格范围=%s  网格盖住雾范围=%s" % [
		str(RustFog.bounds()), str(RustWire.bounds()),
		str(RustWire.bounds().encloses(RustFog.bounds()))])
	# 快进：驱动节点每秒才扫一次网格，这里直接把钟拨过去
	for _i in 12:
		RustWire.tick(30.0)
	var all := RustFog.blobs()
	if all.is_empty():
		print("[s2b-smoke] 没有雾团")
		quit(1)
		return
	var c: Vector2 = (all[0] as Dictionary).get("center", Vector2.ZERO)
	var at := Vector3(c.x, 0.0, c.y)
	var far := Vector3(c.x + 3000.0, 0.0, c.y)
	print("[s2b-smoke] 雾心 (%.0f, %.0f) 浓度=%.2f 草量=%.2f 载具乘区=%.2f（雾外 %.2f）" % [
		c.x, c.y, RustFog.density_at(at), RustWire.growth_at(at),
		RustWire.speed_mult(at), RustWire.speed_mult(far)])
	print("[s2b-smoke] any_growth=%s（地表装饰层靠这个开关决定要不要重铺）" % str(RustWire.any_growth()))
	# 世界雾毯：在真实场景里能不能建起来（要拿到地形的高度场和噪声图）
	print("[s2b-smoke] 世界雾毯=%s  雾心 uniform=%s  uniform 团数=%d" % [
		"建好了" if (view != null and view.has_mesh()) else "没建起来",
		str(view.blob_xy()[0]) if view != null else "-",
		view.blob_count_uniform() if view != null else -1])
	quit(0)
