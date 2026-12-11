extends SceneTree
## 建 / 补 `data/tuning/rust.tres`（数值编辑器里的第九张表"锈潮敌人"）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/gen_rust_tuning.gd
##
## 只负责"把表建出来"：给 `RustDefs.GROUPS` 里每个分组在 `by_key` 下开一个
## **空字典**，面板里就能选到它、往里加字段。**不烘任何数值** —— 空着就是
## 走 `rust_defs.gd` 里的策划案基线。
##
## 已经填过值的分组不动（只补缺失的），所以这个脚本可以放心重跑。

const OUT := "res://games/duckov/data/tuning/rust.tres"


func _init() -> void:
	var t := load(OUT) as TuningTable
	var created := false
	if t == null:
		t = TuningTable.new()
		created = true
	if t.title == "":
		t.title = "锈潮敌人"
	if t.note == "":
		t.note = "锈潮（蜂群 / 啃食者 / 屠夫）的数值覆盖层。\n" \
			+ "一个分组 = rust_defs.gd 里的一类基线；没填的字段 = 用策划案基线。\n" \
			+ "改完点「应用到数据」→ 合并进 RustDefs，场上单位下一次决策生效（不跑生成器）。\n" \
			+ "字段含义：见 docs/01_策划设计/WorldX_敌人系统_策划案_v1.md，代码里 RustDefs 的注释也标了出处。"
	var added := 0
	for g in RustDefs.GROUPS:
		var name := str(g)
		if not t.by_key.has(name):
			t.by_key[name] = {}
			added += 1
	var err := ResourceSaver.save(t, OUT)
	print("[gen_rust_tuning] %s：%s，分组 %d 个（新增 %d），err=%d" % [
		OUT, "新建" if created else "已存在", t.by_key.size(), added, err])
	quit(0 if err == OK else 1)
