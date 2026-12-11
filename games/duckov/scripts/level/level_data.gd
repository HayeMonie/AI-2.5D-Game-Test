extends RefCounted
const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")
## MAP.0 / M-01 —— 关卡数据路径解析：把"data/<kind>_level34.tres"这类写死
## 的路径，按当前关卡 id 换成"data/<kind>_<id>.tres"。
##
## 只做一件事：**换得到就换，换不到就用原来的**。所以：
##   - 当前 id 是 level34（历史遗留路径）→ 结果与原来逐字相同
##   - 新图没配 <kind>_<id>.tres → 退回老路径，不会静默变空
##   - 新图配了 → 自动用新图那份，不用改调用方
##
## 这样"换 id 即可跑通另一张图"才成立：调用方不用知道自己跑的是哪张图。
## 映射关系不写死在这里：约定 data/<kind>_<id>.tres，谁的图谁放自己的文件。

const DATA_DIR := "res://games/duckov/data"


## kind 形如 "rust_zones" / "logi_sites"，fallback 是调用方原来的常量路径
static func layout(kind: String, fallback: String) -> String:
	var id := LevelRegistry.current_id()
	if id.is_empty() or kind.is_empty():
		return fallback
	var p := "%s/%s_%s.tres" % [DATA_DIR, kind, id]
	if ResourceLoader.exists(p) or FileAccess.file_exists(p + ".remap"):
		return p
	return fallback


## 当前关卡的数据文件在不在（给报告 / 自检用）
static func has(kind: String) -> bool:
	var p := "%s/%s_%s.tres" % [DATA_DIR, kind, LevelRegistry.current_id()]
	return ResourceLoader.exists(p) or FileAccess.file_exists(p + ".remap")


## 列出 data/ 下所有 <kind>_<id>.tres 的 id，写"欠债清单"用
static func ids_with(kind: String) -> Array[String]:
	var out: Array[String] = []
	var da := DirAccess.open(DATA_DIR)
	if da == null:
		return out
	var prefix := kind + "_"
	var suffix := ".tres"
	da.list_dir_begin()
	var n := da.get_next()
	while n != "":
		if (n as String).begins_with(prefix) and (n as String).ends_with(suffix):
			out.append((n as String).substr(prefix.length(),
				(n as String).length() - prefix.length() - suffix.length()))
		n = da.get_next()
	da.list_dir_end()
	out.sort()
	return out
