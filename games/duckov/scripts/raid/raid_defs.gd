class_name RaidDefs
extends RefCounted
## 局内循环（SYS.1 / SYS.1b）的数值与阶段定义。
##
## 六段循环：出生 → 野外搜刮 → 回安全区卸货 → 主城攻坚 → 核心掉落 → 护送 → 结算。
## **没有撤离、没有读条、没有局内时间限制**（S-04 那条计时按用户决策取消）：
## 三区自由进出，胜负只由"某阵营把核心送回自己安全区"这一件事终结。
## 所以这里不存任何时长 / 超时字段——不存在的值不该在表里占位。
##
## 数值走 `data/tuning/raid.tres` 覆盖（和后勤一个路子：`num()` 是唯一入口）。

const GROUPS: Array[String] = ["raid", "safe"]

# ---------------------------------------------------------------- 六段

const PHASE_BOOT := "boot"
const PHASE_GATHER := "gather"
const PHASE_UNLOAD := "unload"
const PHASE_ASSAULT := "assault"
const PHASE_CORE := "core"
const PHASE_ESCORT := "escort"
const PHASES: Array[String] = [
	PHASE_BOOT, PHASE_GATHER, PHASE_UNLOAD, PHASE_ASSAULT, PHASE_CORE, PHASE_ESCORT]

const PHASE_NAME := {
	PHASE_BOOT: "出生",
	PHASE_GATHER: "野外搜刮",
	PHASE_UNLOAD: "回安全区卸货",
	PHASE_ASSAULT: "主城攻坚",
	PHASE_CORE: "核心争夺",
	PHASE_ESCORT: "护送核心",
}

const PHASE_HINT := {
	PHASE_BOOT: "在安全区里，出发去野外搜刮",
	PHASE_GATHER: "野外搜刮：采集点 / 容器 / 信号源",
	PHASE_UNLOAD: "把货运回安全区，卸到设施交互点（5 m 内按 E）",
	PHASE_ASSAULT: "主城攻坚：拿下能源区 / 主城",
	PHASE_CORE: "核心掉了，抢到它",
	PHASE_ESCORT: "带着核心回自己安全区 —— 徒步慢但隐蔽，车载快但显眼",
}

# ---------------------------------------------------------------- 基线

const BASE_RAID := {
	"core_pickup_reach": 2.8,   # 核心拾取距离（和信号源同宽）
	"unload_reach": 5.0,        # 设施交互点距离（和后勤站点同宽）
	"escort_sample_m": 2.0,     # 护送距离采样步长：走够 2 m 记一次，别每帧记
}

## 安全区几何。蓝队那颗圆来自 `ZoneLayout` 的 spawn 锚点，
## 几何跟着 `data/faction.tres` 走（这里只是它读不到时的回退基线，别再改出第二个数）。
## 蓝队（左上）安全区圆心 = 出生点 (220, -620)，半径 90 m = 母基地设施群的尺度；
## 橙队（右下）原是蓝队关于主战场椭圆圆心 C(980, -400) 的镜像 (1740, -180)，
## 两边到 C 都是 791 m。但地图本身不对称：蓝队区是空地，橙队镜像点压在
## 主城建筑群（水塔 / 墙体 / 车位）上，圆心无法站人。
## SYS.15 把橙队整颗圆沿 +Z 平移 96 m 到 (1740, -84)：真实主场景 12 m 网格
## 扫描下 90 m 圆内净空 100%，圆心 / 17 摊位 / 5 后勤点 / 机坪 / NavMesh 全过。
## 新点到 C 为 823 m（比旧点多 32 m，约 4%），仍比镜像点更远离资源区椭圆，
## 归一化距离 > 1.211，"家门口在野外 WILD" 的约束不变。以 32 m 对称性换整圆净空。
## 单机下橙队只有一个用处：给 `gm_enemy_deliver()` 验证负局分支。
const BASE_SAFE := {
	"ally_x": 220.0, "ally_z": -620.0, "ally_r": 90.0,
	"enemy_x": 1740.0, "enemy_z": -84.0, "enemy_r": 90.0,
}

static var _runtime: Dictionary = {}
static var _booted := false
## 走 `preload` 而不是全局类名：这两个新脚本互相引用，用类名会在对方还没被
## 登记进全局类缓存时编译失败（项目里没有 autoload，缓存是导入期生成的）。
const _TUNING := preload("res://games/duckov/scripts/raid/raid_tuning.gd")


## 代码基线 + 配置覆盖 -> 运行时字典
static func boot() -> void:
	_runtime.clear()
	var t := _TUNING.table()
	for g in GROUPS:
		var key := str(g)
		var merged := base_group(key).duplicate()
		var over := t.by_key.get(key, {}) as Dictionary
		for k in over:
			merged[k] = over[k]
		_runtime[key] = merged
	_booted = true


## 出厂基线（不含配置覆盖）。编辑器列可填字段时用。
static func base_group(group: String) -> Dictionary:
	match group:
		"raid":
			return BASE_RAID
		"safe":
			return BASE_SAFE
	return {}


static func _group(group: String) -> Dictionary:
	if not _booted:
		boot()
	return _runtime.get(group, {}) as Dictionary


static func num(group: String, key: String, fallback := 0.0) -> float:
	return float(_group(group).get(key, fallback))


static func effective(group: String) -> Dictionary:
	return _group(group).duplicate()


# ---------------------------------------------------------------- 阶段

static func phase_name(phase: String) -> String:
	return str(PHASE_NAME.get(phase, phase))


static func phase_hint(phase: String) -> String:
	return str(PHASE_HINT.get(phase, ""))


## 段的序号（比较"推进到哪了"用，-1 = 不认识）
static func phase_index(phase: String) -> int:
	return PHASES.find(phase)
