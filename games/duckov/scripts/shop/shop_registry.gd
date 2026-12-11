class_name ShopRegistry
extends RefCounted
## 商店目录 -> 资源索引（和 `ItemRegistry` 一个路子）。
## 表由 `tools/gen_shop_data.gd` 生成；用 `load` 而不是 `preload`，
## 这样表还没生成时脚本也能过编译（返回空表而不是报错）。

const DB_PATH := "res://games/duckov/data/shops/shop_db.tres"
const SITES_PATH := "res://games/duckov/data/shops/shop_sites.tres"
## BUG-235 统一商人 id（企微 11/18 第 71 行）：每阵营只摆 1 个 ShopMerchant，
## 用这个 id 把全品类货架聚合到同一块面板，按 ItemDefs.Category 页签过滤。
## 两阵营共用同一套 ShopData 表（货与价完全一致），所以一个 id 就够；阵营由
## 实体的 faction 区分。C5：sites()/db() 仍走 load()，.pck 里的 .tres.remap 不受影响。
const UNIFIED_MERCHANT_ID := "Merchant_Unified"

static var _db: ShopDatabase = null
static var _db_tried := false
static var _sites: ShopSites = null
static var _sites_tried := false


static func db() -> ShopDatabase:
	if not _db_tried:
		_db_tried = true
		_db = load(DB_PATH) as ShopDatabase
		if _db == null:
			push_warning("[shop_registry] 没有 %s，先跑 gen_shop_data.gd" % DB_PATH)
	return _db


static func sites() -> ShopSites:
	if not _sites_tried:
		_sites_tried = true
		_sites = load(SITES_PATH) as ShopSites
	return _sites


static func all() -> Array[ShopData]:
	var d := db()
	return [] if d == null else d.shops


## path_id 是本体给商店的唯一编号，世界里每个商人实体按它认自己的货架
static func by_path_id(path_id: int) -> ShopData:
	for s in all():
		if s != null and s.path_id == path_id:
			return s
	return null


## 按 merchant_id 找货架。BUG-235：传入 UNIFIED_MERCHANT_ID 时返回全部商店
## （统一商人聚合全品类）；其余 id 保持逐字精确匹配，供旧目录对齐等存量逻辑使用。
static func by_merchant(merchant_id: String) -> Array[ShopData]:
	var out: Array[ShopData] = []
	if merchant_id == UNIFIED_MERCHANT_ID:
		for s in all():
			if s != null:
				out.append(s)
		return out
	for s in all():
		if s != null and s.merchant_id == merchant_id:
			out.append(s)
	return out


static func entry_count() -> int:
	var n := 0
	for s in all():
		if s != null:
			n += s.entries.size()
	return n


## 这条 path_id 是不是"任务才解锁的货架"（本体 `quest_unlocks`）
static func is_quest_unlock(path_id: int) -> bool:
	var d := db()
	return false if d == null else d.quest_unlock_paths.has(path_id)


## BUG.2 数据门禁：商店表里每一行都必须能落到 ItemRegistry。
## 返回问题列表（空 = 通过）。空 id / 未知 id / 同店重复 id / 价格缺失
## 都会带 path_id + merchant + 行号，CI、启动自检和人工审计共用这一份。
static func validate() -> Array[String]:
	var out: Array[String] = []
	var paths := {}
	for shop in all():
		if shop == null:
			out.append("空 ShopData")
			continue
		if shop.path_id <= 0:
			out.append("%s：path_id 缺失" % shop.merchant_id)
		if paths.has(shop.path_id):
			out.append("%s：path_id %d 重复" % [shop.merchant_id, shop.path_id])
		paths[shop.path_id] = true
		out.append_array(validate_one(shop))
	return out


## 单店门禁：合成测试数据也能直接喂进来，验证“空 / 未知 / 重复 / 缺价”会报。
static func validate_one(shop: ShopData) -> Array[String]:
	var out: Array[String] = []
	if shop == null:
		out.append("空 ShopData")
		return out
	var seen := {}
	for i in shop.entries.size():
		var e := shop.entries[i] as ShopEntryData
		if e == null:
			out.append("%s[%d]：空 entry" % [shop.merchant_id, i])
			continue
		if e.item_id == "":
			out.append("%s[%d]：item_id 为空（type=%d）" % [
				shop.merchant_id, i, e.type_id])
			continue
		if seen.has(e.item_id):
			out.append("%s[%d]：item_id 重复 %s" % [
				shop.merchant_id, i, e.item_id])
		seen[e.item_id] = true
		if ItemRegistry.item_by_id(e.item_id) == null:
			out.append("%s[%d]：item_id 未知 %s" % [
				shop.merchant_id, i, e.item_id])
		if e.max_stock <= 0:
			out.append("%s[%d]：max_stock 缺失 %s" % [
				shop.merchant_id, i, e.item_id])
		if e.price_factor <= 0.0:
			out.append("%s[%d]：price_factor 缺失 %s" % [
				shop.merchant_id, i, e.item_id])
	var vseen := {}
	for j in shop.vehicle_entries.size():
		var v := shop.vehicle_entries[j] as VehicleShopEntryData
		if v == null or v.vehicle_id == "":
			out.append("%s 载具[%d]：vehicle_id 为空" % [shop.merchant_id, j])
			continue
		if vseen.has(v.vehicle_id):
			out.append("%s 载具[%d]：重复 %s" % [
				shop.merchant_id, j, v.vehicle_id])
		vseen[v.vehicle_id] = true
		if v.price <= 0:
			out.append("%s 载具[%d]：价格缺失 %s" % [
				shop.merchant_id, j, v.vehicle_id])
	return out


## 主客同源签名：排序后的 path/item/type/价格因子。联机欢迎包可以拿它比对。
static func signature() -> String:
	var rows: Array[String] = []
	for shop in all():
		if shop == null:
			continue
		for e in shop.entries:
			if e != null and e.item_id != "":
				rows.append("%d|%s|%d|%.4f|%d" % [
					shop.path_id, e.item_id, e.type_id, e.price_factor, e.max_stock])
		for v in shop.vehicle_entries:
			if v != null and v.vehicle_id != "":
				rows.append("%d|veh:%s|%d" % [shop.path_id, v.vehicle_id, v.price])
	rows.sort()
	return str(rows.hash())
