extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_marker_lib.gd"
const LevelMarkerSpec := preload("res://games/duckov/scripts/level/level_marker_spec.gd")
## MAP.0 / M-10 —— 一张图的标记清单（可破坏墙 / 钥匙门 / 凭证门）。
##
## 这份资源就是"物件清单字段统一"的产物：不管是命名自动认出来的还是人工补的，
## 落盘后每条都是同一套字段，玩法侧（开锁、爆破、门禁）只读它，不用再各解析
## 各的正则。字段表见 FIELDS，缺一个都会被 level_markers.gd 的审计点名。
##
## 落盘位置：res://games/duckov/data/levels/<id>_markers.tres
## 报告：res://tools/_out/level/<id>/markers.csv

## 统一字段表（顺序即 CSV 列顺序）。改名要同步改 level_markers.gd 的写表与审计。
const FIELDS: Array[String] = [
	"marker_id",          # <id>:<type>:<n> 稳定 id
	"type",               # door_open / door_key / door_credential / destructible
	"source_name",        # 源实例名（instances.csv 的 name）
	"family",             # 预制体家族名（去掉尾部的 _1 / _01_9 之类实例号）
	"tile",               # 所属 tile 序号
	"pos_x", "pos_y", "pos_z",   # 世界坐标（AABB 中心）
	"size_x", "size_y", "size_z",  # AABB 尺寸（米）
	"require_item_id",    # 我们的物品 id（key_*），钥匙 / 凭证门必填
	"require_item_type_id",  # 原作 TypeID（int）
	"credential_level",   # 凭证等级（ColorCard 层级），凭证门必填
	"hp",                 # 耐久，可破坏件必填 >0（自动候选不给默认值）
	"danger_hp",          # 濒危阈值
	"breach_tool",        # explosive / melee / none
	"breach_radius",      # 爆破半径（米）
	"passage_w", "passage_h",  # 破坏 / 开锁后应形成的通行口
	"save_key",           # 存档键（原作 Breakable.saveKey）
	"origin",             # auto_name / manual / il
	"status",             # ok / debt
	"notes",
]

@export var id := ""
## 每条一个 Dictionary，键就是 FIELDS
@export var entries: Array = []
## 生成时间（ISO-ish，Godot 的 Time.get_datetime_string_from_system）
@export var generated_at := ""
@export var spec_summary: Dictionary = {}


func entry_count() -> int:
	return entries.size()


func by_type(t: String) -> Array:
	var out: Array = []
	for e in entries:
		var d := e as Dictionary
		if (d.get("type", "") as String) == t:
			out.append(d)
	return out


func count_by_type() -> Dictionary:
	var out := {}
	for t in LevelMarkerSpec.types():
		out[t] = 0
	for e in entries:
		var t2: String = (e as Dictionary).get("type", "") as String
		out[t2] = int(out.get(t2, 0)) + 1
	return out


## 没补齐字段的（status=debt）
func debts() -> Array:
	var out: Array = []
	for e in entries:
		var d := e as Dictionary
		if (d.get("status", "") as String) == "debt":
			out.append(d)
	return out


## 按 marker_id 取一条
func find(marker_id: String) -> Dictionary:
	for e in entries:
		var d := e as Dictionary
		if (d.get("marker_id", "") as String) == marker_id:
			return d
	return {}


## 字段完整性：返回缺字段名数组（status=debt 用）
func missing(e: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var t: String = e.get("type", "") as String
	for f in LevelMarkerSpec.required_fields(t):
		var v: Variant = e.get(f, "")
		if v == null:
			out.append(f)
			continue
		var s := str(v)
		if s.is_empty() or s == "0" or s == "-1":
			out.append(f)
	return out


static func empty_row() -> Dictionary:
	var d := {}
	for f in FIELDS:
		d[f] = ""
	return d


static func defaults() -> Resource:
	var s: Resource = (load(SCRIPT_PATH) as Script).new()
	s.resource_name = "markers"
	return s
