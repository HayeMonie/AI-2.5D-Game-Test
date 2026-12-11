class_name RustRepair
extends RefCounted
## 锈蚀下游（S3）：把 `AttributesComponent.rust` 这个只被写的数字，换成三件玩家
## 真的能感知的事 —— 卡壳率 / 噪音放大 / 维修费。
##
## 上游《锈潮_S3_锈蚀下游_移植说明》§3。三条线的共同点是**锈蚀不直接杀人**：
## 它让枪变钝、让人变响、让修枪变贵，终点是"你得回去修枪"（敌人文档 §3.4）。
## 也只有"噪音放大"这条是自带放大的惩罚：被咬 → 更响 → 更大 POI → 更多蜂群
## → 被咬更多，闭环自己转起来。
##
## 取值一律走 `RustDefs.num(GROUP, ...)`，编辑器里改了立刻生效（见 rust_defs.gd 顶部）。
##
## 与 S2 锈雾的接口是**弱**的：`fog_density_at()` 在 S2 还没落地时恒返回 0，
## 于是 S3 可以先单独接上卡壳，雾做完了那边不用改这里。

## 数值表里的分组名（rust_defs.gd 的 GROUPS / RustTuning.group_label）
const GROUP := "rust_downstream"
## S2 锈雾脚本的路径。用运行时 load 而不是直接写 `RustFog`，是为了在 S2 落地
## **之前**这一份也能编译通过（直接引用一个还不存在的全局类名会报解析错）。
const FOG_PATH := "res://games/duckov/scripts/ai/rust/rust_fog.gd"

static var _fog: GDScript = null
static var _fog_tried := false


## GM 总开关（GM 面板"锈蚀 / 维修"区那个"锈蚀"开关）。关掉 = 整条锈蚀下游停摆：
## 源头 `AttributesComponent.add_rust()` 不再累积，比例一律按 0 算，于是卡壳率 0、
## 噪音不放大、维修不加价。它是进程内静态状态（关掉面板、切场景都还在），
## 重开游戏回到默认开；不进存档。
static var rust_enabled := true


## GM 面板调这个。只管开关本身：把玩家身上已攒的锈蚀清零是 GM 面板那一层的事
##（它会在关的同时调一次 `clear_rust()`），这里保持"只出数"的边界。
static func set_rust_enabled(on: bool) -> void:
	rust_enabled = on


## 卡壳率 0..1。三个输入：锈蚀比例 + 枪口所在处的雾浓度（S2 提供，没雾就传 0）
## + 天气附加（S-58，雨 / 风暴给枪机单独叠一层，与 fog_jam 分开累加，
## 这样"擦干净枪"和"等天晴"是两件事，互不抵消）。
## 公式：`jam_base + jam_max × 锈蚀 + fog_jam × 雾浓度 + weather`，率都进表（都标 [待调]）。
static func jam_chance(rust_ratio: float, fog_density := 0.0, weather := 0.0) -> float:
	if not rust_enabled:
		return 0.0
	var base := RustDefs.num(GROUP, "jam_base", 0.0)
	var mx := RustDefs.num(GROUP, "jam_max", 0.30)
	var fog := RustDefs.num(GROUP, "fog_jam", 0.15)
	return clampf(base + mx * _ratio(rust_ratio) + fog * _ratio(fog_density) + maxf(weather, 0.0), 0.0, 1.0)


## 卡壳硬直（秒）。比空仓的 0.25 s 长是故意的：卡壳要够烦才逼人回去修。
static func jam_cooldown() -> float:
	return RustDefs.num(GROUP, "jam_cooldown", 0.6)


## 每次卡壳啃掉多少武器耐久。锈蚀咬的是枪机不是弹匣，所以卡壳不耗弹、啃耐久。
static func jam_wear() -> float:
	return RustDefs.num(GROUP, "rust_wear", 2.0)


## 噪音强度倍率（只放大强度，不动半径 —— 见 §3.2 那句"更响 ≠ 传更远"）。
static func noise_scale(rust_ratio: float) -> float:
	if not rust_enabled:
		return 1.0
	return 1.0 + RustDefs.num(GROUP, "noise_rust_mult", 0.8) * _ratio(rust_ratio)


## 工程 / 医疗一次除锈清多少点（§6：可清除，但要花一个动作）。
static func clean_amount() -> float:
	return RustDefs.num(GROUP, "clean_rust_per_action", 25.0)


## 修一件东西要多少钱（S3 只出数不收钱 —— 扣钱与商店 UI 在阶段 1 的安全区商人）。
##
## 公式：`缺失百分比 × repair_cost_per_pct% × 物品原价 × (1 + 锈蚀加价 × 锈蚀比例)`
## 也就是"每缺 1% 耐久花原价的 repair_cost_per_pct%"，锈得越狠单价越高。
## 修满（durability_ratio = 1）恒为 0。
static func cost_of(durability_ratio: float, rust_ratio: float, base_value: int) -> int:
	var missing_pct := (1.0 - _ratio(durability_ratio)) * 100.0
	var per := RustDefs.num(GROUP, "repair_cost_per_pct", 1.0)
	var surcharge := RustDefs.num(GROUP, "repair_rust_surcharge", 0.5)
	var rr := 0.0 if not rust_enabled else _ratio(rust_ratio)
	var price := per * missing_pct * 0.01 * float(maxi(base_value, 0))
	price *= 1.0 + surcharge * rr
	return maxi(int(ceil(price)), 0)


## 直接问一堆东西修好要多少钱。没有耐久概念的物品（子弹 / 药）返回 0。
static func cost_of_stack(stack: ItemStack, rust_ratio: float) -> int:
	if stack == null or stack.data == null or stack.data.max_durability <= 0.0:
		return 0
	return cost_of(stack.durability_ratio(), rust_ratio, stack.value())


## 某个世界坐标的锈雾浓度 0..1（S2）。S2 没落地 / 脚本里还没有这个方法 → 恒 0。
static func fog_density_at(pos: Vector3) -> float:
	if not _fog_tried:
		_fog_tried = true
		if ResourceLoader.exists(FOG_PATH):
			_fog = load(FOG_PATH) as GDScript
	if _fog == null or not _fog.has_method("density_at"):
		return 0.0
	return _ratio(float(_fog.call("density_at", pos)))


static func _ratio(v: float) -> float:
	return clampf(v, 0.0, 1.0)
