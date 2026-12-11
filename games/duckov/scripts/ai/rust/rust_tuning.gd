class_name RustTuning
extends RefCounted
## 锈潮敌人数值的配置入口：`data/tuning/rust.tres`（数值编辑器里叫"锈潮敌人"）。
##
## 和另外八张物品表的差别：**它不需要跑生成器**。物品表改完要重跑
## `gen_item_data.gd` 把数值烘进 .tres；锈潮的数值本来就是运行时读的，
## 所以"保存 + 应用到数据"只是把表合并进 `RustDefs` 的运行时字典，
## 场上单位下一次决策（蜂群 0.5 s 一次、屠夫每帧）就吃到新值。
##
## 结构：`by_key` 的键就是 `RustDefs.GROUPS` 里的分组名
## （swarm / gnawer / butcher / weights_* / vehicle / threat / noise_*）。
## 没写进表的字段 = 用 `rust_defs.gd` 里的策划案基线。

const TABLE := "rust"
const DIR := "res://games/duckov/data/tuning"

static var _cache: TuningTable = null


static func reload() -> void:
	_cache = null


## 读表。文件不存在时给一张空的（编辑器里可以照样往里加条目）。
static func table() -> TuningTable:
	if _cache != null:
		return _cache
	var path := "%s/%s.tres" % [DIR, TABLE]
	var t := load(path) as TuningTable
	if t == null:
		push_warning("[rust-tuning] 读不到 %s，按代码基线跑" % path)
		t = TuningTable.new()
		t.title = "锈潮敌人"
	_cache = t
	return t


## "应用到数据"：合并进 RustDefs 的运行时字典。
static func apply() -> void:
	reload()
	RustDefs.boot()


## 编辑器左边"＋ 分组"下拉里能选的分组。
static func group_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for g in RustDefs.GROUPS:
		out.append(str(g))
	return out


## 编辑器里字段名 -> 中文标签。没列出的就显示字段名本身。
const LABELS := {
	# 蜂群
	"cluster_min": "一簇最少几只", "cluster_max": "一簇最多几只",
	"brain_hz": "簇脑决策频率 Hz",
	"speed_patrol": "巡逻速度 m/s", "speed_alert": "警戒速度 m/s",
	"speed_converge": "汇聚速度 m/s",
	"alert_score": "警戒阈值（加权分）", "converge_score": "汇聚阈值（加权分）",
	"contact": "接触距离 m",
	"bite_damage": "咬一口的伤害", "bite_interval": "咬的间隔 秒",
	"bite_rust": "咬一口附加锈蚀",
	"search_time": "扑空后搜索 秒", "unit_hp": "单只血量",
	# 啃食者
	"speed": "移动速度 m/s", "carry_speed": "运载速度 m/s",
	"dismantle_corpse": "拆一具尸体 秒", "dismantle_wreck": "拆一堆残骸 秒",
	"hp": "血量", "weak_mult": "打弱点关节的伤害倍率", "reach": "够到目标的距离 m",
	# 屠夫
	"lock_score": "锁定阈值（加权分）", "lose_heat_sec": "脱离热源多久放弃 秒",
	"flip_min": "单次掀车最小伤害", "flip_max": "单次掀车最大伤害",
	"flip_interval": "掀车间隔 秒",
	"melee_damage": "对徒步玩家近战伤害", "melee_interval": "近战间隔 秒",
	# 锈行者
	"speed_notice": "察觉后速度 m/s", "speed_crawl": "断腿爬行速度 m/s",
	"hits_needed": "连续刷新几次才盯上", "heat_ceiling": "热源上限（超过就丢掉）",
	"perception_range": "感知上限 m", "lose_time": "信号断供多久放弃 秒",
	"follow_min": "跟随时保持的最近距离 m", "follow_max": "跟随时保持的最远距离 m",
	"lunge_range": "扑击距离 m", "lunge_time": "扑击位移时长 秒",
	"lunge_cooldown": "扑击冷却 秒", "lunge_whiff": "扑空硬直 秒",
	"grab_time": "纠缠时长 秒", "grab_damage": "纠缠每次伤害",
	"grab_interval": "纠缠伤害间隔 秒", "grab_rust": "纠缠每次附加锈蚀",
	"grab_move_mult": "抓住时玩家移速乘区",
	"crawl_hp_ratio": "断腿血量比例",
	# 权重 / 噪音 / 载具 / 威胁 共用的键名
	"shake": "震动", "heat": "热源", "radio": "无线电",
	"radius": "有效半径 m", "decay": "POI 衰减 秒",
	"tire_hp": "轮胎 HP", "engine_hp": "引擎 HP", "armor_hp": "装甲 HP",
	"tire_speed_mult": "轮胎废 → 极速乘区",
	"engine_speed_mult": "引擎废 → 极速乘区",
	"engine_accel_mult": "引擎废 → 加速乘区",
	"armor_damage_mult": "装甲废 → 车体受伤乘区",
	"swarm": "蜂群簇", "gnawer": "啃食者", "butcher": "屠夫", "husk": "锈行者",
	"turret": "炮塔",
	"zone_resource": "资源区预算",
	"zone_energy": "能源区预算", "zone_city": "主城预算",
	"density_min": "密度系数下限", "density_max": "密度系数上限",
	# 分区
	"wander_margin": "游走点占分区半径的比例",
	# 尸体与掉落（S5）
	"loot_range": "多近能搜尸体 m",
	"loot_time": "搜一次要多久 秒",
	"drop_corpse_ttl": "尸体在地上躺多久 秒",
	"rust_unit_drop_chance": "锈潮单位死亡留残骸的概率",
	"serial_visible": "枪械序号是否显示（1 = 显示）",
	# 锈蚀下游（S3）
	"jam_base": "无锈蚀时的卡壳率", "jam_max": "锈蚀满时的卡壳率",
	"fog_jam": "雾浓度 1.0 额外卡壳", "jam_cooldown": "卡壳硬直 秒",
	"noise_rust_mult": "锈蚀满时噪音放大倍数", "rust_wear": "每次卡壳扣的耐久",
	"repair_cost_per_pct": "每缺 1% 耐久 = 原价的百分之几",
	"repair_rust_surcharge": "锈蚀对维修费的加价系数",
	"clean_rust_per_action": "一次除锈清多少锈蚀",
	"fog_lung": "锈肺（留位，未实装）",
	# 锈雾（S2）。"radius" 沿用噪音那条"有效半径 m"，别重复定义把它覆盖掉
	"drift_speed": "漂移速度 m/s",
	"rust_per_sec": "浓度 1.0 每秒加多少锈蚀",
	"comm_cut": "断通讯的雾浓度",
	"path_samples": "穿雾系数采样点数",
	"night_vision_cut": "夜视失效的雾浓度（未实装）",
	"wire_grow_rate": "导线草 雾中每秒生长量",
	"wire_decay_rate": "导线草 无雾每秒衰退量",
	"wire_speed_mult": "导线草 长满 → 载具极速乘区",
	"wire_foot_mult": "导线草 长满 → 徒步速度乘区",
	# 产出设备（S4）
	"hp_resource": "资源区设备血量", "hp_energy": "能源区设备血量",
	"respawn_base": "预算满时的补簇间隔 秒", "respawn_min": "补簇间隔下限 秒",
	"initial_clusters": "开局一共摆几簇蜂群", "initial_producers": "资源区开局摆几台设备",
	"dismantle_noise": "拆设备的噪音倍率",
}


## 某个分组能填哪些字段（= 代码基线里已经有的键；想加新键得先加到基线里）。
static func field_keys(group: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for k in RustDefs.base_group(group).keys():
		out.append(str(k))
	out.sort()
	return out


## 分组名的中文说明，显示在面板顶部那行灰字里。
static func group_label(group: String) -> String:
	match group:
		"swarm":
			return "蜂群"
		"gnawer":
			return "啃食者"
		"butcher":
			return "屠夫"
		"weights_swarm":
			return "权重 蜂群"
		"weights_gnawer":
			return "权重 啃食者"
		"weights_butcher":
			return "权重 屠夫"
		"vehicle":
			return "载具部件"
		"threat":
			return "威胁预算"
		"zone":
			return "分区"
		"corpse":
			return "尸体与掉落"
		"rust_downstream":
			return "锈蚀下游"
		"fog":
			return "锈雾"
		"producer":
			return "产出设备"
	return "噪音 " + group.substr(6)


static func label_of(key: String) -> String:
	return str(LABELS.get(key, key))
