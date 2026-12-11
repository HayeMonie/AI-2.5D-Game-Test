extends SceneTree
## 建 / 补 `data/tuning/economy.tres`（数值编辑器里那张"经济"表）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/gen_economy_tuning.gd
##
## 只负责"把表建出来"：给 `EconomyDefs.GROUPS` 里每个分组在 `by_key` 下开一个
## **空字典**，面板里就能选到它、往里加字段。**不烘任何数值** —— 空着就是走
## `economy_defs.gd` 里的出厂基线。
##
## 已经填过值的分组不动（只补缺失的），所以这个脚本可以放心重跑。

const OUT := "res://games/duckov/data/tuning/economy.tres"


func _init() -> void:
	var t := load(OUT) as TuningTable
	var created := false
	if t == null:
		t = TuningTable.new()
		created = true
	if t.title == "":
		t.title = "经济"
	if t.note == "":
		t.note = "通用金币与经济系统的数值覆盖层（SYS.6b · S-65 ~ S-75）。\n" \
			+ "一个分组 = economy_defs.gd 里的一类出厂基线；没填的字段 = 用出厂值。\n" \
			+ "改完点「应用到数据」→ 合并进 EconomyDefs，下一次买卖 / 运输 / 结算就吃到新值（不跑生成器）。\n" \
			+ "字段含义：见 docs/01_策划设计/WorldX_经济系统设计_v1.md 与 EconomyDefs 的注释。"
	var added := 0
	for g in EconomyDefs.GROUPS:
		var name := str(g)
		if not t.by_key.has(name):
			t.by_key[name] = {}
			added += 1
	var err := ResourceSaver.save(t, OUT)
	print("[gen-economy-tuning] %s：%s，分组 %d 个（新增 %d），err=%d" % [
		OUT, "新建" if created else "已存在", t.by_key.size(), added, err])
	quit(0 if err == OK else 1)
