extends SceneTree
## 生成商店数据（SYS.4 · S-18）：`data/shops/shop_db.tres` + `shop_sites.tres`。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/gen_shop_data.gd
##
## 真相源是 `docs/ref/data/shops.json`：32 家商店 + 12 张货架表（717 行）+
## 13 个"任务才解锁的货架"。价格走本体 `StockShop.ConvertPrice` 的公式
## （见 `scripts/shop/shop_defs.gd`），这里**不改任何数值**，本体多少就多少。
##
## 货架行里的 `our_id` 有 80 行在我们 `data/items` 里没有对应资源（多半是我们
## 没做的口径子弹 / Boss 专属配件），这些行照样写进表但 `item_id` 留空 ——
## 运行时自然不上架，并写进 `tools/_out/shop_quest_audit.txt` 备查。
##
## 摆点：32 家商店在两个安全区各摆一套（共 64 个实体）。这是当前这一版的
## 安排（用户要求"所有商人先都放在安全区，两区一致"），挪位置改这张表就行，
## 不用改代码。

const JSON_PATH := "res://docs/ref/data/shops.json"
const ITEMS_JSON := "res://docs/ref/data/items.json"
const DIR_SHOPS := "res://games/duckov/data/shops"
const DB_PATH := DIR_SHOPS + "/shop_db.tres"
const SITES_PATH := DIR_SHOPS + "/shop_sites.tres"
const AUDIT_DIR := "res://games/duckov/tools/_out"
const AUDIT_PATH := AUDIT_DIR + "/shop_quest_audit.txt"
const VehicleShopEntry := preload(
	"res://games/duckov/scripts/shop/vehicle_shop_entry_data.gd")

## 我方新增的载具商人（不来自原作 shops.json）：
## 两个安全区共用一张货架表，各自只卖本阵营；价格是低成本档。
const VEHICLE_SHOP_PATH := 900001
const VEHICLE_SHOP_ID := "Merchant_Vehicle"
const VEHICLE_SHOP_NAME := "载具商人"
## 载具商人站位（相对各自出生点）。车位由 VehicleShopService 负责摆，
## 这里只把“柜台”摆在车位旁边、且不与出生点/已有商人重叠的位置。
const VEHICLE_SITE_OFFSETS := {
	"ally": Vector2(24.0, 14.0),
	"enemy": Vector2(30.0, 12.0),
}
## 与 `VehicleDefs.ORDER_ALL` / `VehicleShopService.PRICES` 对齐：十档全上架（含
## 油罐车、运输直升机、V-65 喷气机）。`veh_shop` 门禁会对拍货架价与提车价，
## 改一处要改两处；`vehicle_shop_test.gd` 的 gen_order == catalog() 也按这个顺序对拍。
const VEHICLE_ORDER: Array[String] = [
	"vehicle_moto", "vehicle_sedan", "vehicle_van",
	"vehicle_pickup", "vehicle_buggy", "vehicle_apc",
	"vehicle_multigunner", "vehicle_tanker", "vehicle_heli_transport",
	"vehicle_jet",
]
const VEHICLE_PRICES := {
	"vehicle_moto": 6000,
	"vehicle_sedan": 18000,
	"vehicle_van": 30000,
	"vehicle_pickup": 45000,
	"vehicle_buggy": 55000,
	"vehicle_multigunner": 55000,
	"vehicle_apc": 160000,
	"vehicle_tanker": 90000,
	"vehicle_heli_transport": 260000,
	"vehicle_jet": 320000,
}

## 两个安全区（`data/faction.tres`）：蓝队 / 橙队各摆一整套相同的商人
const SAFE_ZONES: Array[Dictionary] = [
	{"faction": "ally", "x": 220.0, "z": -620.0},
	{"faction": "enemy", "x": 1740.0, "z": -84.0},
]
## 内环 14 个 / 外环 18 个。半径取 50 与 72：安全区半径 90 装得下，
## 又避开了 S9 那批后勤站点（离圆心最远 42 m，最近的一圈间隔 8 m，
## 两边 reach 都是 5 m，不会互相抢 E）
const RING_INNER := 50.0
const RING_INNER_N := 14
const RING_OUTER := 72.0
const RING_OUTER_N := 18

var _t2o: Dictionary = {}
var _our_ids: Dictionary = {}
var _missing: Array[String] = []
var _no_localization: Array[String] = []


func _initialize() -> void:
	Loc.ensure()
	_load_item_maps()
	var raw: Variant = _read_json(JSON_PATH)
	if raw == null:
		quit(1)
		return
	var db := ShopDatabase.new()
	db.quest_unlock_paths = _int_array(raw.get("quest_unlocks", []), "path_id")
	db.shops = _build_shops(raw.get("shops", []), raw.get("profiles", []))
	db.note = "由 tools/gen_shop_data.gd 生成：%d 家商店（含 1 家我方载具商人）/ %d 行物品货架 / %d 个任务解锁货架。价格公式 = 本体 StockShop.ConvertPrice；载具价格见 VEHICLE_PRICES。" % [
		db.shops.size(), _entry_total(db), db.quest_unlock_paths.size()]
	_save(db, DB_PATH)
	var sites := _build_sites(db)
	_save(sites, SITES_PATH)
	_write_audit(db)
	print("[gen_shop] 商店 %d 家 / 物品货架 %d 行 / 摆点 %d 个 / 载具 %d 款 / 缺物品 %d 行" % [
		db.shops.size(), _entry_total(db), sites.sites.size(), VEHICLE_ORDER.size(),
		_missing.size()])
	quit(0)


# ---------------------------------------------------------------- 货架

func _build_shops(shops: Array, profiles: Array) -> Array[ShopData]:
	var by_merchant := {}
	for p in profiles:
		by_merchant[str(p.get("merchant_id", ""))] = p.get("entries", [])
	var out: Array[ShopData] = []
	for s in shops:
		var d := ShopData.new()
		d.merchant_id = str(s.get("merchant_id", ""))
		d.path_id = int(s.get("path_id", 0))
		d.display_name_key = str(s.get("display_name_key", ""))
		d.sell_factor = float(s.get("sell_factor", 0.5))
		d.refresh_after_hours = float(s.get("refresh_after_hours", 0.0))
		d.refresh_stock_on_start = bool(s.get("refresh_stock_on_start", false))
		d.return_cash = bool(s.get("return_cash", false))
		d.account_available = bool(s.get("account_available", false))
		d.display_name = Loc.merchant_name(d.merchant_id, d.display_name_key)
		if d.display_name == d.merchant_id and d.merchant_id != "":
			_no_localization.append(d.merchant_id)
		d.entries = _build_entries(by_merchant.get(d.merchant_id, []))
		out.append(d)
	out.append(_build_vehicle_shop())
	return out


func _build_vehicle_shop() -> ShopData:
	var d := ShopData.new()
	d.merchant_id = VEHICLE_SHOP_ID
	d.path_id = VEHICLE_SHOP_PATH
	d.display_name = VEHICLE_SHOP_NAME
	d.entries = []
	for id in VEHICLE_ORDER:
		var e := VehicleShopEntry.new()
		e.vehicle_id = id
		e.price = int(VEHICLE_PRICES.get(id, 0))
		d.vehicle_entries.append(e)
	return d


func _build_entries(raw_entries: Array) -> Array[ShopEntryData]:
	var out: Array[ShopEntryData] = []
	for e in raw_entries:
		var en := ShopEntryData.new()
		en.type_id = int(e.get("type_id", 0))
		en.max_stock = maxi(int(e.get("max_stock", 1)), 1)
		en.price_factor = float(e.get("price_factor", 1.0))
		en.possibility = float(e.get("possibility", 1.0))
		en.force_unlock = bool(e.get("force_unlock", false))
		en.lock_in_demo = bool(e.get("lock_in_demo", false))
		en.zh = str(e.get("zh", ""))
		# 优先用导表给的 our_id；它没落在我们物品表里时，再按 type_id 反查一次
		var our := str(e.get("our_id", ""))
		if our == "" or not _our_ids.has(our):
			var alt := str(_t2o.get(en.type_id, ""))
			if alt != "" and _our_ids.has(alt):
				our = alt
		if our != "" and _our_ids.has(our):
			en.item_id = our
		else:
			_missing.append("%s(type=%d)" % [str(e.get("our_id", "")), en.type_id])
			# BUG.2：没有对应物品资源的行不再以“空 item_id”写进货架表。
			# 运行时本来就会跳过它们，留着空行只会让数据门禁必须开特例，
			# 也给“买不了（no_item）”留下误判空间。缺失清单仍写审计。
			continue
		out.append(en)
	return out


func _entry_total(db: ShopDatabase) -> int:
	var n := 0
	for s in db.shops:
		n += s.entries.size()
	return n


# ---------------------------------------------------------------- 摆点

## 32 家商店 × 2 个安全区 = 64 个实体。两环摆，内环先摆满再上外环。
func _build_sites(db: ShopDatabase) -> ShopSites:
	var s := ShopSites.new()
	s.display_name = "全部商人 + 载具商人（两个安全区各一套）"
	var i := 0
	for sh in db.shops:
		if sh.is_vehicle_shop():
			for z in SAFE_ZONES:
				var off := VEHICLE_SITE_OFFSETS.get(str(z["faction"]),
					Vector2.ZERO) as Vector2
				s.sites.append({
					"id": "shop_%d_%s" % [sh.path_id, str(z["faction"])],
					"path_id": sh.path_id,
					"merchant_id": sh.merchant_id,
					"name": sh.display_name,
					"pos": Vector2(float(z["x"]) + off.x,
						float(z["z"]) + off.y),
					"safe": true,
					"faction": str(z["faction"]),
				})
			continue
		for z in SAFE_ZONES:
			var p := _ring_pos(i)
			s.sites.append({
				"id": "shop_%d_%s" % [sh.path_id, str(z["faction"])],
				"path_id": sh.path_id,
				"merchant_id": sh.merchant_id,
				"name": sh.display_name,
				"pos": Vector2(float(z["x"]) + p.x, float(z["z"]) + p.y),
				"safe": true,
				"faction": str(z["faction"]),
			})
		i += 1
	s.note = "内环 %.0f m / 外环 %.0f m 摆原货架；另在每个安全区出生点旁摆 1 名载具商人（蓝 +24,+14 / 橙 +30,+12）。共 %d 个摆点。" % [
		RING_INNER, RING_OUTER, s.sites.size()]
	return s


func _ring_pos(i: int) -> Vector2:
	if i < RING_INNER_N:
		var a := TAU * float(i) / float(RING_INNER_N)
		return Vector2(cos(a), sin(a)) * RING_INNER
	var k := i - RING_INNER_N
	var a2 := TAU * float(k) / float(RING_OUTER_N) + PI / float(RING_OUTER_N)
	return Vector2(cos(a2), sin(a2)) * RING_OUTER


# ---------------------------------------------------------------- 内部

func _load_item_maps() -> void:
	var items: Variant = _read_json(ITEMS_JSON)
	if items != null:
		for r in items:
			_t2o[int(r.get("type_id", 0))] = str(r.get("our_id", ""))
	ItemRegistry.ensure_loaded()
	for d in ItemRegistry.items():
		_our_ids[d.id] = true


func _read_json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("[gen_shop] 读不到 %s" % path)
		return null
	var txt := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(txt)
	if parsed == null:
		push_error("[gen_shop] %s 不是合法 JSON" % path)
		return null
	return parsed


func _int_array(rows: Array, key: String) -> Array[int]:
	var out: Array[int] = []
	for r in rows:
		out.append(int((r as Dictionary).get(key, 0)))
	return out


func _save(res: Resource, path: String) -> void:
	DirAccess.make_dir_recursive_absolute(DIR_SHOPS)
	var err := ResourceSaver.save(res, path)
	if err != OK:
		push_error("[gen_shop] 存盘失败 %s（%d）" % [path, err])
		return
	print("[gen_shop] %s 已写入" % path)


## 审计：哪些货架行没有物品、哪些商人没有中文名。这两类都不会崩，
## 但会让 UI 上露出本体 id，得让人看得见。
func _write_audit(db: ShopDatabase) -> void:
	DirAccess.make_dir_recursive_absolute(AUDIT_DIR)
	var lines: Array[String] = []
	lines.append("=== SYS.4 商店数据审计 ===")
	lines.append("商店 %d 家 / 货架 %d 行 / 任务解锁货架 %d 个 / 摆点 %d 个" % [
		db.shops.size(), _entry_total(db), db.quest_unlock_paths.size(),
		db.shops.size() * SAFE_ZONES.size()])
	lines.append("")
	lines.append("--- 各商店货架行数 ---")
	for s in db.shops:
		var liv := 0
		for e in s.entries:
			if e.item_id != "":
				liv += 1
		lines.append("  %-28s path=%-8d 行=%-4d（可上架 %d） 卖价系数 %.2f  名=%s" % [
			s.merchant_id, s.path_id, s.entries.size(), liv, s.sell_factor, s.display_name])
	lines.append("")
	lines.append("--- 载具商人货架 ---")
	for s in db.shops:
		if not s.is_vehicle_shop():
			continue
		var vs: Array[String] = []
		for e in s.vehicle_entries:
			vs.append("%s=%d" % [e.vehicle_id, e.price])
		lines.append("  path=%d 名=%s 款=%d：%s" % [
			s.path_id, s.display_name, s.vehicle_entries.size(), " / ".join(vs)])
	lines.append("")
	lines.append("--- 未生成物品的货架行（%d 行，运行时不上架）---" % _missing.size())
	for m in _missing:
		lines.append("  " + m)
	lines.append("")
	lines.append("--- 无本地化名的商人（UI 显示本体 id）---")
	var uniq: Array[String] = []
	for m in _no_localization:
		if not uniq.has(m):
			uniq.append(m)
	for m in uniq:
		lines.append("  " + m)
	if uniq.is_empty():
		lines.append("  （无）")
	var f := FileAccess.open(AUDIT_PATH, FileAccess.WRITE)
	if f == null:
		push_error("[gen_shop] 写不了审计文件 %s" % AUDIT_PATH)
		return
	f.store_string("\n".join(lines) + "\n")
	f.close()
	print("[gen_shop] 审计 -> %s" % AUDIT_PATH)
