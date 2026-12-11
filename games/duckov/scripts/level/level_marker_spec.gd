extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_marker_spec.gd"
## MAP.0 / M-10 —— 可破坏墙（炸药）与钥匙 / 凭证门的标记规范（资源化）。
##
## 原作侧的事实源（IL，见 docs/ref/il/TeamSoda.Duckov.Core.cs）：
##   `Door : MonoBehaviour` 只是门扇动画，锁不锁看它挂的 `InteractableBase`：
##     `NoRequireItem => !interact.requireItem`，钥匙是 `requireItemId`（int，
##     `[ItemTypeID]`）。`MasterKeysManager.IsActive(requireItemId)` 那条分支
##     就是"凭证门"（门禁卡 / 万能钥匙）。
##   `Breakable : MonoBehaviour` 是可破坏件：`simpleHealth`（耐久）、
##     `dangerHealth`（濒危阈值）、`createExplosion` + `explosionRadius`
##     （破坏时连带爆破，也就是炸药那一档）、三档 visual、可存档 `saveKey`。
##
## 我们这边的现实：导出的 unity_<id>.tscn 只剩节点名，Unity 组件不在里面，
## 所以自动提取只能靠命名（origin=auto_name），真正的 require_item_id /
## 耐久得由人工标记补齐（origin=manual）。标记统一字段见 level_marker_lib.gd，
## 缺字段的候选不会被悄悄丢掉，而是标成 欠债（debt）进报告。
##
## 新图想改判定就改这份资源，不改代码。

# ---------- 命名识别 ----------
## 门扇：与 M-08 同一套门名，M-10 只在其上再判"要不要凭证"
@export var door_regex := "(?i)(^|[^a-z])(door|gate|shutter)"
## 载具门 / 柜门：是门但不是关卡门禁，不进 M-10 清单
## （car 不加裸匹配：会把门禁卡门 Card 一起吃掉）
@export var door_skip_regex := "(?i)(snow ?car|car[0-9]|truck|vehicle|tank[0-9]|heli|boat|ship|wardrobe|cabinet|fridge|locker|oven|microwave|bus[0-9]|_bus)"
## 像"上了锁"的门：命中才算 door_key（要钥匙），其余门归 door_open。
## 只靠命名认不出钥匙，所以这一档天然是欠债，等人工标记补齐。
@export var locked_door_regex := "(?i)(lock|key|vault|credential|secure|card|prison|cell|safe|steel|metal|jail|lab)"
## 可破坏：炸药墙 / 木板 / 路障 / 残墙
@export var destructible_regex := "(?i)(break|crack|destroy|destruct|bomb|c4|explos|barricade|plank|board|ruin_?wall|weak_?wall)"
## 明显不是可破坏的（避免把 Board 招牌、DoorBoard 之类误判成炸药墙）
@export var destructible_skip_regex := "(?i)(sign|decal|paper|note|book)"
## 凭证门：钥匙 / 卡类物品里带这些标签的算凭证（原作 MasterKeysManager 那条路）
@export var credential_tag_regex := "(?i)(colorcard|keycard|masterkey|access)"
## 只有这些目录下的物品能当钥匙（原作 ItemStatsSystem 的 key 类）
@export var key_item_dir := "key"

# ---------- 可破坏件默认值（人工没填就用这些） ----------
## 注意：自动候选**不套用**默认值。耐久只有关卡设计说了算，套默认值等于
## 替设计拍板"这堵墙能炸"，所以自动候选一律是 debt，等人工确认。
@export var default_hp := 100.0
## 濒危阈值占耐久的比例（原作 dangerHealth=50 / maxHealth）
@export var danger_ratio := 0.5
@export var default_breach_tool := "explosive"
@export var default_breach_radius := 3.0
## 破坏后要能过人：通行口最小宽高（与 M-08 的 carve_min_w / carve_h 同源）
@export var breach_passage_w := 1.6
@export var breach_passage_h := 2.4
## 超过这个厚度就不该判成"一炸就开的墙"（那是承重结构）
@export var max_destructible_thickness := 1.2
## 低于这个高度就不该判成"可破坏墙"（那是地板 / 台面 / 招牌）
@export var min_destructible_height := 1.5

# ---------- 审计阈值 ----------
## 一张图至少要有这些候选才说明提取生效（0 候选 = 没跑 / 规则写错）
@export var warn_if_candidates_below := 0
## 欠债占比上限（候选里没补齐字段的比例），超了判红
@export var max_debt_ratio := 1.0
## 可破坏件的最大跨度（米），超过基本是整栋房子被误判
@export var max_destructible_span := 40.0


## 合法类型（新增类型要先在这里登记，audit 才认）
##   door_open       普通门：不需要凭证，只是给 M-08 一份门清单，无必填字段
##   door_key        钥匙门：要 require_item_id
##   door_credential 凭证门：要 require_item_id + credential_level
##   destructible    可破坏件：要 hp + breach_tool
static func types() -> Array[String]:
	return ["door_open", "door_key", "door_credential", "destructible"]


## 每类必填字段。空串 = 不强制（debt 只点名不判红）
static func required_fields(type: String) -> Array[String]:
	match type:
		"door_open":
			return []
		"door_key":
			return ["require_item_id", "require_item_type_id"]
		"door_credential":
			return ["require_item_id", "require_item_type_id", "credential_level"]
		"destructible":
			return ["hp", "breach_tool"]
	return []


func summary() -> Dictionary:
	return {
		"door_regex": door_regex,
		"door_skip_regex": door_skip_regex,
		"locked_door_regex": locked_door_regex,
		"destructible_regex": destructible_regex,
		"credential_tag_regex": credential_tag_regex,
		"default_hp": default_hp,
		"default_breach_tool": default_breach_tool,
		"default_breach_radius": default_breach_radius,
		"breach_passage_w": breach_passage_w,
		"breach_passage_h": breach_passage_h,
		"min_destructible_height": min_destructible_height,
		"max_destructible_thickness": max_destructible_thickness,
	}


static func defaults() -> Resource:
	var s: Resource = (load(SCRIPT_PATH) as Script).new()
	s.resource_name = "default_marker_spec"
	return s
