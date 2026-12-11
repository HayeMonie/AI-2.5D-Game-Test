extends SceneTree
## 从 `docs/ref/data/loot.json` 生成 `data/loot/loot.tres`（S-11）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/gen_loot.gd
##
## 只落"摇几件"这一层：`containers` 按 `inventory_size` 分桶并把完全相同的
## 条目合并成 `weight`，`spawners` 同理；`level_configs` 原样落倍率。
## 本体 loot.json 里的 `min_random_cash` / `max_random_cash` 是解包时的野值
## （上亿的 int，明显不是钱数），所以现金数量不落表，现金照常作为普通物品
## 参与摇号。

const SRC := "res://docs/ref/data/loot.json"
const OUT := "res://games/duckov/data/loot/loot.tres"


func _init() -> void:
	var raw: Variant = _read_json(SRC)
	if raw == null:
		push_error("[gen_loot] 读不到 %s" % SRC)
		quit(1)
		return
	var db := LootDatabase.new()
	db.containers = _buckets(raw.get("containers", []) as Array, true)
	db.spawners = _buckets(raw.get("spawners", []) as Array, false)
	db.level_configs = _levels(raw.get("level_configs", []) as Array)
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	var err := ResourceSaver.save(db, OUT)
	if err != OK:
		push_error("[gen_loot] 存盘失败 %s（%d）" % [OUT, err])
		quit(1)
		return
	print("[gen_loot] containers=%d spawners=%d levels=%d -> %s" % [
		db.containers.size(), db.spawners.size(), db.level_configs.size(), OUT])
	quit(0)


## 合并成 {键 -> weight}：完全一样的 (size, min, max, expected, chance) 只留一条。
func _buckets(list: Array, is_container: bool) -> Array[Dictionary]:
	var acc: Dictionary = {}
	for one in list:
		var e := one as Dictionary
		var c := e.get("count", {}) as Dictionary
		var lo := int(c.get("min", 0))
		var hi := int(c.get("max", 0))
		var exp := float(c.get("expected", (lo + hi) * 0.5))
		var chance := float(e.get("active_chance", 1.0)) if is_container \
			else float(e.get("spawn_chance", 1.0))
		# 键必须是字符串：GDScript 的 Dictionary 按引用哈希数组，
		# 拿数组当键会每条都自成一组，合并不掉。
		var key := "%d|%d|%d|%.3f|%.3f" % [
			int(e.get("inventory_size", 0)) if is_container else 0,
			lo, hi, snappedf(exp, 0.001), snappedf(chance, 0.001)]
		if not acc.has(key):
			acc[key] = {
				# size 必须是整数本身：`key[0]` 拿到的是字符串首字符，
				# 16 格会被记成 1 格，分桶全乱。
				"size": int(e.get("inventory_size", 0)) if is_container else 0,
				"min": lo, "max": hi, "expected": exp,
				"active": chance if is_container else 1.0,
				"spawn": chance if not is_container else 1.0,
				"weight": 0.0,
			}
		var d := acc[key] as Dictionary
		d["weight"] = float(d["weight"]) + 1.0
	var out: Array[Dictionary] = []
	for key in acc:
		out.append(acc[key] as Dictionary)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["size"]) != int(b["size"]):
			return int(a["size"]) < int(b["size"])
		return float(a["min"]) < float(b["min"]))
	return out


func _levels(list: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for one in list:
		var e := one as Dictionary
		out.append({
			"path_id": int(e.get("path_id", -1)),
			"item_mult": float(e.get("lootbox_item_count_multiplier", 1.0)),
			"quality_mult": float(e.get("loot_box_high_quality_chance_multiplier", 1.0)),
			"is_raid": bool(e.get("is_raid_map", false)),
		})
	return out


func _read_json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var text := f.get_as_text()
	f.close()
	return JSON.parse_string(text)
