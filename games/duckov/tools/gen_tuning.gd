extends SceneTree
## 把"当前生效的数值"导出成八张配置表（data/tuning/*.tres）。
##
## 用法：
##   $gd --headless --script res://games/duckov/tools/gen_tuning.gd   （$gd = Godot 编辑器可执行文件）
##
## 第一次跑完这八张表就带着现在的数值（护甲值 / 背包格数 / 弹种倍率 …），
## 之后在编辑器里改数值、重跑 gen_item_data / gen_weapon_data 就能全量生效。
## 想"恢复出厂设置"再跑一次这个脚本即可（会按当前 .tres 重新导出）。
##
## N-20：每张表的 note 末尾都会追加"来源"段，形如
##   `字段 ← 原作 · Core.cs:23797 DamageHash`
##   `字段 ← 原作数据 · docs/ref/data/items.json:value`
##   `字段 ← 我方策划案 · games/duckov/SHOOTING.md`
## 由 `tools/num/tuning_sources.py` 逐条回查 IL 行号 / 真相 JSON，对不上就判红。

const DIR := "res://games/duckov/data/tuning"

var _counts: Dictionary = {}

## 八张表每个字段的出处。Core.cs = docs/ref/il/TeamSoda.Duckov.Core.cs；
## ISS.cs = docs/ref/il/ItemStatsSystem.cs。改这里 = 改所有表的来源声明。
const SRC := {
	"core": [
		"base_capacity ← 原作 · Core.cs:7037 InventoryCapacity；Core.cs:6310 InventoryCapacityHash；Core.cs:7745 UpdateInventoryCapacity",
		"base_max_weight ← 原作 · Core.cs:6763 MaxWeight；Core.cs:6242 maxWeightHash",
		"base_max_health ← 原作 · Core.cs:9552 defaultMaxHealth；Core.cs:9632 MaxHealth；Core.cs:9545 maxHealthHash",
		"base_max_energy ← 原作 · Core.cs:6799 MaxEnergy；Core.cs:6252 maxEnergyHash",
		"base_max_water ← 原作 · Core.cs:6842 MaxWater；Core.cs:6258 maxWaterHash",
		"base_walk_speed ← 原作 · Core.cs:6566 CharacterWalkSpeed；Core.cs:6198 walkSpeedHash",
		"base_run_speed ← 原作 · Core.cs:6634 CharacterRunSpeed；Core.cs:6202 runSpeedHash",
		"base_max_stamina ← 原作 · Core.cs:6705 MaxStamina；Core.cs:6230 maxStaminaHash",
		"dash_stamina_cost ← 原作 · Core.cs:4322 staminaCost",
		"grid_columns ← 原作 · Core.cs:102553 contentLayout（GridLayoutGroup 的 constraintCount 就是列数）",
		"quick_slots ← 原作 · Core.cs:102568 shortcutsRange；Core.cs:102797 constraintCount",
	],
	# 下面三张是 WorldX 自己加的系统，原作没有，整表算"我方策划案"。
	"rust": [
		"swarm ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md（原作无锈潮系统）",
		"gnawer ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md",
		"butcher ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md",
		"husk ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md",
		"corpse ← 我方策划案 · docs/02_实现移植/锈潮_S5_尸体与装备转手_移植说明.md",
		"producer ← 我方策划案 · docs/02_实现移植/锈潮_S4_产线与断供_移植说明.md",
		"rust_downstream ← 我方策划案 · docs/02_实现移植/锈潮_S3_锈蚀下游_移植说明.md",
		"fog ← 我方策划案 · docs/02_实现移植/锈潮_S2_锈雾_移植说明.md",
		"zone ← 我方策划案 · docs/02_实现移植/锈潮_S1_分区系统_移植说明.md",
		"defense ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md",
		"threat ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md",
		"vehicle ← 我方策划案 · docs/02_实现移植/载具系统_Godot移植说明.md",
		"noise_* ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md（听觉权重，原作无）",
		"weights_* ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md（目标选择的加权权重）",
		"core ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md（锈潮全局基线）",
		"* ← 我方策划案 · docs/01_策划设计/WorldX_敌人系统_策划案_v1.md（字段含义见 rust_tuning.gd 的 LABELS）",
	],
	"logi": [
		"node ← 我方策划案 · docs/02_实现移植/锈潮_S8_后勤_移植说明.md",
		"refine ← 我方策划案 · docs/02_实现移植/锈潮_S8_后勤_移植说明.md",
		"stockpile ← 我方策划案 · docs/02_实现移植/锈潮_S8_后勤_移植说明.md",
		"outpost ← 我方策划案 · docs/02_实现移植/锈潮_S8_后勤_移植说明.md",
		"transport ← 我方策划案 · docs/02_实现移植/锈潮_S8_后勤_移植说明.md",
		"score ← 我方策划案 · docs/02_实现移植/锈潮_S8_后勤_移植说明.md",
		"* ← 我方策划案 · docs/02_实现移植/锈潮_S8_后勤_移植说明.md（字段含义见 logi_tuning.gd 的 LABELS）",
	],
	"raid": [
		"raid ← 我方策划案 · docs/02_实现移植/锈潮_S9_循环与胜负_移植说明.md",
		"safe ← 我方策划案 · docs/02_实现移植/锈潮_S9_循环与胜负_移植说明.md",
		"* ← 我方策划案 · docs/02_实现移植/锈潮_S9_循环与胜负_移植说明.md（字段含义见 raid_tuning.gd 的 LABELS）",
	],
	"armor": [
		"armor ← 原作 · Core.cs:5824 armorHash；Core.cs:9700 BodyArmor；Core.cs:9893 ignoreArmor",
		"durability ← 原作 · ISS.cs:3324 MaxDurability",
		"move_speed ← 原作 · Core.cs:6675 CharacterMoveability",
	],
	"helmet": [
		"armor ← 原作 · Core.cs:5824 armorHash；Core.cs:9712 HeadArmor；Core.cs:9893 ignoreArmor",
		"durability ← 原作 · ISS.cs:3324 MaxDurability",
		"move_speed ← 原作 · Core.cs:6675 CharacterMoveability",
	],
	"backpack": [
		"capacity ← 原作 · Core.cs:7037 InventoryCapacity；Core.cs:7740 SetCapacity",
		"weight_bonus ← 原作 · Core.cs:6763 MaxWeight",
		"move_speed ← 原作 · Core.cs:6675 CharacterMoveability",
		"durability ← 原作 · ISS.cs:3324 MaxDurability",
	],
	"container": [
		"capacity ← 原作 · ISS.cs:2311 Capacity；ISS.cs:2781 SetCapacity",
		"columns ← 我方策划案 · docs/03_规范标准/数值配置表_使用说明.md（原作是 Unity 网格布局列数，IL 没有常量）",
		"categories ← 我方策划案 · docs/03_规范标准/数值配置表_使用说明.md（原作靠 Tag 过滤，未抽成常量）",
	],
	"food": [
		"heal ← 原作 · Core.cs:98451 healValue；Core.cs:98534 Heal",
		"energy ← 原作 · Core.cs:98553 energyValue；Core.cs:98613 AddEnergy",
		"water ← 原作 · Core.cs:98555 waterValue；Core.cs:98617 AddWater",
		"time ← 原作 · ISS.cs:3162 UseTime；Core.cs:5061 Item.UseTime",
		"cost ← 我方策划案 · docs/03_规范标准/数值配置表_使用说明.md（原作按耐久扣：Core.cs:98461 durabilityUsage）",
	],
	"medic": [
		"heal ← 原作 · Core.cs:98451 healValue；Core.cs:98534 Heal",
		"energy ← 原作 · Core.cs:98553 energyValue；Core.cs:98613 AddEnergy",
		"water ← 原作 · Core.cs:98555 waterValue；Core.cs:98617 AddWater",
		"time ← 原作 · ISS.cs:3162 UseTime；Core.cs:5061 Item.UseTime",
		"cost ← 我方策划案 · docs/03_规范标准/数值配置表_使用说明.md（原作按耐久扣：Core.cs:98461 durabilityUsage）",
	],
	"weapon": [
		"damage ← 原作 · Core.cs:23797 DamageHash",
		"rpm ← 原作 · Core.cs:23775 ShootSpeedHash",
		"capacity ← 原作 · Core.cs:26526 Capacity；Core.cs:26458 CapacityHash",
		"reload_time ← 原作 · Core.cs:23783 ReloadTimeHash",
		"reload_speed_gain ← 原作 · Core.cs:23993 CharacterReloadSpeedGain",
		"burst_count ← 原作 · Core.cs:23803 BurstCountHash",
		"crit_rate ← 原作 · Core.cs:23813 CritRateHash",
		"crit_damage_factor ← 原作 · Core.cs:23815 CritDamageFactorHash",
		"bullet_speed ← 原作 · Core.cs:23805 BulletSpeedHash",
		"bullet_distance ← 原作 · Core.cs:23807 BulletDistanceHash",
		"dmg_over_distance ← 原作 · Core.cs:23801 DmgOverDistanceHash",
		"penetrate ← 原作 · Core.cs:23809 PenetrateHash",
		"armor_piercing ← 原作 · Core.cs:23819 ArmorPiercingHash",
		"armor_break ← 原作 · Core.cs:23821 ArmorBreakHash",
		"scatter_hip ← 原作 · Core.cs:23839 DefaultScatterHash",
		"scatter_hip_max ← 原作 · Core.cs:23843 MaxScatterHash",
		"scatter_hip_grow ← 原作 · Core.cs:23847 ScatterGrowHash",
		"scatter_hip_recover ← 原作 · Core.cs:23851 ScatterRecoverHash",
		"scatter_ads ← 原作 · Core.cs:23841 DefaultScatterHashADS",
		"scatter_ads_max ← 原作 · Core.cs:23845 MaxScatterHashADS",
		"scatter_ads_grow ← 原作 · Core.cs:23849 ScatterGrowHashADS",
		"scatter_ads_recover ← 原作 · Core.cs:23853 ScatterRecoverHashADS",
		"scatter_factor ← 原作 · Core.cs:23835 ScatterFactorHash",
		"scatter_factor_ads ← 原作 · Core.cs:23837 ScatterFactorHashADS",
		"recoil_v ← 原作 · Core.cs:23855 RecoilVMinHash；Core.cs:23857 RecoilVMaxHash",
		"recoil_h ← 原作 · Core.cs:23859 RecoilHMinHash；Core.cs:23861 RecoilHMaxHash",
		"recoil_v_min ← 原作 · Core.cs:23855 RecoilVMinHash",
		"recoil_v_max ← 原作 · Core.cs:23857 RecoilVMaxHash",
		"recoil_h_min ← 原作 · Core.cs:23859 RecoilHMinHash",
		"recoil_h_max ← 原作 · Core.cs:23861 RecoilHMaxHash",
		"recoil_time ← 原作 · Core.cs:23869 RecoilTimeHash",
		"recoil_recover ← 原作 · Core.cs:23867 RecoilRecoverHash",
		"recoil_recover_time ← 原作 · Core.cs:23871 RecoilRecoverTimeHash",
		"recoil_control ← 原作 · Core.cs:6306 recoilControlHash；Core.cs:7013 RecoilControl",
		"ads_time ← 原作 · Core.cs:23829 AdsTimeHash",
		"ads_move_multiplier ← 原作 · Core.cs:23875 AdsWalkSpeedMultiplierHash",
		"ads_aim_distance ← 原作 · Core.cs:23827 ADSAimDistanceFactorHash",
		"aim_turn_speed ← 原作 · Core.cs:6681 CharacterAimTurnSpeed；Core.cs:6220 AimTurnSpeed",
		"move_speed_multiplier ← 原作 · Core.cs:23873 MoveSpeedMultiplierHash",
		"sound_range ← 原作 · Core.cs:23817 SoundRangeHash",
		"explosion_damage ← 原作 · Core.cs:23893 bulletExplosionDamageHash",
		"explosion_range ← 原作 · Core.cs:23887 bulletExplosionRangeHash",
		"explosion_damage_multiplier ← 原作 · Core.cs:24033 ExplosionDamageMultiplier",
		"bleed_chance ← 原作 · Core.cs:23891 BulletBleedChanceHash",
		"buff_chance ← 原作 · Core.cs:23877 BuffChanceHash",
		"durability ← 原作 · ISS.cs:3324 MaxDurability",
		"max_durability ← 原作 · ISS.cs:3324 MaxDurability",
		"element ← 原作 · Core.cs:26477 element",
		"pellets ← 我方策划案 · games/duckov/SHOOTING.md（原作逐枪散弹数，IL 没有统一常量）",
		"bullet_life ← 我方策划案 · games/duckov/SHOOTING.md（原作子弹存活由射程推算）",
		"bullet_drop ← 我方策划案 · games/duckov/SHOOTING.md（原作无弹道下坠参数）",
		"move_scatter ← 我方策划案 · games/duckov/SHOOTING.md（原作移动散布无独立常量）",
		"scatter_recover_delay ← 我方策划案 · games/duckov/SHOOTING.md",
		"shot_angle ← 我方策划案 · games/duckov/SHOOTING.md（散弹扇形角，原作无此参数）",
		"swing_arc_degrees ← 我方策划案 · games/duckov/SHOOTING.md（近战挥击弧度）",
		"attack_range ← 我方策划案 · games/duckov/SHOOTING.md（近战攻击距离）",
		"fuse_time ← 我方策划案 · games/duckov/SHOOTING.md（原作手雷引信在预制体上，IL 无常量）",
		"element_ratio ← 我方策划案 · games/duckov/SHOOTING.md（原作只存元素类型，无占比概念）",
		"element_power ← 我方策划案 · games/duckov/SHOOTING.md",
		"recoil_kick ← 我方策划案 · games/duckov/SHOOTING.md（手感项，原作无对应数值）",
		"recoil_pitch_degrees ← 我方策划案 · games/duckov/SHOOTING.md",
		"durability_cost ← 我方策划案 · games/duckov/SHOOTING.md（原作按 bullet 常量扣：Core.cs:23897 DurabilityCost）",
		"*_mul ← 我方策划案 · docs/03_规范标准/数值配置表_使用说明.md（乘区旋钮，1.0 = 不改；原作每把枪写死常量）",
	],
	"ammo": [
		"dmg ← 原作 · Core.cs:23885 damageMultiplier",
		"ap ← 原作 · Core.cs:23883 ArmorPiercingGain；Core.cs:24160 bulletArmorPiercingGainHash",
		"brk ← 原作 · Core.cs:23895 ArmorBreakGain",
		"cr ← 原作 · Core.cs:23879 CritRateGain",
		"cdf ← 原作 · Core.cs:23881 CritDamageFactorGain",
		"dc ← 原作 · Core.cs:23897 DurabilityCost",
		"boom ← 原作 · Core.cs:23893 ExplosionDamage；Core.cs:24220 bulletExplosionDamageHash",
		"radius ← 原作 · Core.cs:23887 ExplosionRange；Core.cs:24184 bulletExplosionRangeHash",
		"bleed ← 原作 · Core.cs:23891 bleedChance",
		"buff ← 原作 · Core.cs:23889 buffChanceMultiplier",
		"elem ← 原作 · Core.cs:26477 element",
		"pen ← 我方策划案 · games/duckov/SHOOTING.md（原作子弹常量里没有穿透）",
		"speed ← 我方策划案 · games/duckov/SHOOTING.md（我方档位倍率，原作是角色侧 BulletSpeedMultiplier）",
		"range ← 我方策划案 · games/duckov/SHOOTING.md",
		"scatter ← 我方策划案 · games/duckov/SHOOTING.md",
		"er ← 我方策划案 · games/duckov/SHOOTING.md（元素占比，原作无此概念）",
		"ep ← 我方策划案 · games/duckov/SHOOTING.md",
		"fuse ← 我方策划案 · games/duckov/SHOOTING.md",
		"note ← 我方策划案 · docs/03_规范标准/数值配置表_使用说明.md（一句话说明，文案取自原作 items 表）",
	],
}

## 八张表都有的通用字段（走 ItemTuning._apply_common），出处是原作物品数据。
const COMMON_SRC := [
	"value ← 原作数据 · docs/ref/data/items.json:value",
	"weight ← 原作数据 · docs/ref/data/items.json:weight",
	"stack ← 原作数据 · docs/ref/data/items.json:max_stack",
	"quality ← 原作数据 · docs/ref/data/items.json:quality",
]

## 不由本脚本生成的四张表：只补"来源"段，保证十二张表都有出处。
const EXTRA := ["core", "rust", "logi", "raid"]


func _initialize() -> void:
	ItemRegistry.reload()
	WeaponRegistry.reload()
	DirAccess.make_dir_recursive_absolute(DIR)
	_gen_armor_helmet(ItemDefs.Category.ARMOR, ItemTuning.ARMOR, "护甲", "armor_lv%d", [
		"二级防弹衣的 8.0 对应扣血公式 2/(armor-piercing+2) 的 -80% 减伤。"])
	_gen_armor_helmet(ItemDefs.Category.HELMET, ItemTuning.HELMET, "头盔", "helmet_lv%d", [])
	_gen_backpack()
	_gen_container()
	_gen_use(ItemDefs.Category.FOOD, ItemTuning.FOOD, "食物 / 水",
		{"heal": 0.0, "energy": 12.0, "water": 6.0, "time": 1.0})
	_gen_use(ItemDefs.Category.MEDIC, ItemTuning.MEDIC, "药品",
		{"heal": 20.0, "energy": 0.0, "water": 0.0, "time": 2.5})
	_gen_weapon()
	_gen_ammo()
	_annotate_extra()
	print("[gen_tuning] 配置表=%s" % str(_counts))
	print("[gen_tuning] done")
	quit()


## 给 core / rust / logi / raid 四张表补来源段。表里已经补过的（`note` 里
## 出现"来源（"）就不再动，所以这个脚本可以放心重跑。
func _annotate_extra() -> void:
	for name in EXTRA:
		var path := "%s/%s.tres" % [DIR, name]
		var t := load(path) as TuningTable
		if t == null:
			push_warning("[gen_tuning] 读不到 %s，跳过标源" % path)
			continue
		if t.note.contains("来源（"):
			print("[gen_tuning] %s：来源段已存在，跳过" % name)
			continue
		var out := t.note
		if not out.is_empty():
			out += "\n"
		out += "来源（Core.cs = TeamSoda.Duckov.Core.cs，ISS.cs = ItemStatsSystem.cs）："
		for l in (SRC[name] as Array):
			out += "\n" + String(l)
		t.note = out
		var err := ResourceSaver.save(t, path)
		if err != OK:
			push_error("[gen_tuning] 标源存盘失败 %s（%d）" % [path, err])
		else:
			print("[gen_tuning] %s：补来源段 %d 行" % [name, (SRC[name] as Array).size()])


func _table(name: String, title: String, lines: Array) -> TuningTable:
	var t := TuningTable.new()
	t.title = title
	t.note = _note(name, lines)
	_save(t, name)
	return t


## 正文 + 来源段。`tools/num/tuning_sources.py` 只认 note 里 `←` 那几行。
func _note(name: String, lines: Array) -> String:
	var out := ""
	for l in lines:
		out += ("" if out.is_empty() else "\n") + String(l)
	if SRC.has(name):
		out += "\n来源（Core.cs = TeamSoda.Duckov.Core.cs，ISS.cs = ItemStatsSystem.cs）："
		for l in (SRC[name] as Array):
			out += "\n" + String(l)
		for l in COMMON_SRC:
			out += "\n" + String(l)
	return out


func _save(t: TuningTable, name: String) -> void:
	var path := "%s/%s.tres" % [DIR, name]
	var err := ResourceSaver.save(t, path)
	if err != OK:
		push_error("[gen_tuning] 存盘失败 %s（%d）" % [path, err])
		return
	_counts[name] = t.entry_count()


# ---------------------------------------------------------------- 护甲 / 头盔

## 等级梯度取"基准件"（armor_lv3 / helmet_lv2 这种光杆 id），
## 和梯度不一样的变体件单独写进 by_id，这样改梯度能一次改一批。
func _gen_armor_helmet(cat: int, name: String, title: String, base_fmt: String,
	notes: Array) -> void:
	var t := _table(name, title, [
		"字段：armor 护甲值 · durability 耐久 · move_speed 移速加成",
		"改 by_level 会连带改同等级的所有件；by_id 只改一件。",
	])
	if not notes.is_empty():
		t.note += "\n" + String(notes[0])
	var items := ItemRegistry.items_by_category(cat)
	for d in items:
		var it := d as ItemData
		var lv := ItemTuning.level_of(it.id)
		if lv < 0:
			continue
		if it.id == base_fmt % lv and not t.by_level.has(lv):
			t.by_level[lv] = _armor_entry(it)
	var diff := 0
	for d in items:
		var it := d as ItemData
		var lv := ItemTuning.level_of(it.id)
		if lv < 0:
			continue
		var want := _armor_entry(it)
		var base: Dictionary = t.by_level.get(lv, {}) as Dictionary
		if _same(want, base):
			continue
		t.by_id[it.id] = want
		diff += 1
	_save(t, name)
	print("[gen_tuning] %s：%d 件，梯度 %d 档，单独覆盖 %d 件" % [
		title, items.size(), t.by_level.size(), diff])


func _armor_entry(it: ItemData) -> Dictionary:
	var out := {"armor": it.armor_value, "durability": it.max_durability}
	if it.move_speed_bonus != 0.0:
		out["move_speed"] = it.move_speed_bonus
	return out


func _same(a: Dictionary, b: Dictionary) -> bool:
	for k in a:
		if not b.has(k) or not is_equal_approx(float(a[k]), float(b[k])):
			return false
	for k in b:
		if not a.has(k):
			return false
	return true


# ---------------------------------------------------------------- 背包

func _gen_backpack() -> void:
	var t := _table(ItemTuning.BACKPACK, "背包", [
		"字段：capacity 背包格数 · weight_bonus 负重上限(kg) · move_speed 移速加成 · durability 耐久",
	])
	var items := ItemRegistry.items_by_category(ItemDefs.Category.BACKPACK)
	for d in items:
		var it := d as ItemData
		var lv := ItemTuning.level_of(it.id)
		if lv < 0:
			continue
		if it.id == "backpack_lv%d" % lv and not t.by_level.has(lv):
			t.by_level[lv] = _pack_entry(it)
	for d in items:
		var it := d as ItemData
		if ItemTuning.level_of(it.id) < 0:
			continue
		var want := _pack_entry(it)
		var base: Dictionary = t.by_level.get(ItemTuning.level_of(it.id), {}) as Dictionary
		if _same(want, base):
			continue
		t.by_id[it.id] = want
	_save(t, ItemTuning.BACKPACK)
	print("[gen_tuning] 背包：%d 件，梯度 %d 档" % [items.size(), t.by_level.size()])


func _pack_entry(it: ItemData) -> Dictionary:
	var out := {"capacity": it.capacity_bonus, "weight_bonus": it.weight_bonus}
	if it.move_speed_bonus != 0.0:
		out["move_speed"] = it.move_speed_bonus
	if it.max_durability > 0.0:
		out["durability"] = it.max_durability
	return out


# ---------------------------------------------------------------- 容器

func _gen_container() -> void:
	var t := _table(ItemTuning.CONTAINER, "容器", [
		"字段：capacity 格数 · columns 列数 · categories 只收哪些分类（空 = 什么都收）",
	])
	t.defaults = {"capacity": 6, "columns": 3, "categories": []}
	var items := ItemRegistry.items_by_category(ItemDefs.Category.CONTAINER)
	for d in items:
		var it := d as ItemData
		var cats: Array = []
		for c in it.container_categories:
			cats.append(_cat_name(int(c)))
		t.by_id[it.id] = {
			"capacity": it.container_capacity,
			"columns": it.container_columns,
			"categories": cats,
		}
	_save(t, ItemTuning.CONTAINER)
	print("[gen_tuning] 容器：%d 件" % items.size())


func _cat_name(c: int) -> String:
	return _enum_name(c)


## 分类的中文名只是显示用，配置文件里写枚举名更好认。
func _enum_name(c: int) -> String:
	match c:
		ItemDefs.Category.WEAPON:
			return "WEAPON"
		ItemDefs.Category.ACCESSORY:
			return "ACCESSORY"
		ItemDefs.Category.ARMOR:
			return "ARMOR"
		ItemDefs.Category.HELMET:
			return "HELMET"
		ItemDefs.Category.BACKPACK:
			return "BACKPACK"
		ItemDefs.Category.BULLET:
			return "BULLET"
		ItemDefs.Category.EQUIPMENT:
			return "EQUIPMENT"
		ItemDefs.Category.FOOD:
			return "FOOD"
		ItemDefs.Category.MEDIC:
			return "MEDIC"
		ItemDefs.Category.TOTEM:
			return "TOTEM"
		ItemDefs.Category.CONTAINER:
			return "CONTAINER"
		ItemDefs.Category.MATERIAL:
			return "MATERIAL"
		ItemDefs.Category.KEY:
			return "KEY"
		ItemDefs.Category.QUEST:
			return "QUEST"
		_:
			return "OTHER"


# ---------------------------------------------------------------- 食物 / 药品

func _gen_use(cat: int, name: String, title: String, def: Dictionary) -> void:
	var t := _table(name, title, [
		"字段：heal 回血 · energy 回能量 · water 回水分 · time 使用耗时(秒) · cost 一次用掉几个",
		"defaults 是这一类没单独列出时的默认值。",
	])
	t.defaults = def
	var n := 0
	for d in ItemRegistry.items_by_category(cat):
		var it := d as ItemData
		if not it.is_usable():
			# 这一类里本来没有使用效果的（比如香烟）也要写死成 0，
			# 否则重跑生成器时会被 defaults 补出一个效果来。
			t.by_id[it.id] = {"heal": 0.0, "energy": 0.0, "water": 0.0,
				"time": float(def.get("time", 1.0))}
			continue
		t.by_id[it.id] = {
			"heal": it.use_heal,
			"energy": it.use_energy,
			"water": it.use_water,
			"time": it.use_time,
		}
		n += 1
	_save(t, name)
	print("[gen_tuning] %s：%d 件有使用效果（共 %d 件）" % [
		title, n, ItemRegistry.items_by_category(cat).size()])


# ---------------------------------------------------------------- 枪械

## 枪械不逐把导出（55 把 × 几十个字段太吵），只导出"全局旋钮"：
## by_key 按枪种放乘区，by_id 留给想单独改的那一把。
func _gen_weapon() -> void:
	var t := _table(ItemTuning.WEAPON, "枪械", [
		"字段写 WeaponStats 上的字段名（damage / rpm / capacity 弹匣 / reload_time / scatter_hip / scatter_ads / ads_time / recoil_v / recoil_h / sound_range …）。",
		"写 damage = 绝对值；写 damage_mul = 乘区（1.0 = 不动）。",
		"by_key 按枪种改一批（AR / SMG / SHOTGUN / SNIPER…），by_id 按武器 id 改一把。",
	])
	t.defaults = {"damage_mul": 1.0, "rpm_mul": 1.0, "capacity_mul": 1.0,
		"reload_time_mul": 1.0, "scatter_hip_mul": 1.0, "scatter_ads_mul": 1.0,
		"ads_time_mul": 1.0, "recoil_v_mul": 1.0, "recoil_h_mul": 1.0,
		"bullet_speed_mul": 1.0, "sound_range_mul": 1.0}
	var types: Array = []
	for w in WeaponRegistry.weapons():
		var wd := w as WeaponData
		var key := ItemTuning.gun_type_key(wd.weapon_type)
		if key == "" or types.has(key):
			continue
		types.append(key)
		t.by_key[key] = {}
	_save(t, ItemTuning.WEAPON)
	print("[gen_tuning] 枪械：%d 个枪种，%d 把枪（逐把改填 by_id）" % [
		types.size(), WeaponRegistry.weapons().size()])


# ---------------------------------------------------------------- 子弹

## 按弹种档位导出（穿甲越高伤害倍率越低这套取舍全在这），
## 同一档位里数值不一样的（火箭弹 / 榴弹 / 手雷）单独写 by_id。
func _gen_ammo() -> void:
	var t := _table(ItemTuning.AMMO, "子弹", [
		"字段：dmg 伤害倍率 · ap 穿甲 · brk 碎甲 · pen 穿透 · speed 弹速倍率 · range 射程倍率 · scatter 散布倍率 · er/ep 元素占比与强度 · bleed 流血概率 · buff 异常概率 · elem 元素名 · note 一句话说明",
		"爆炸类另有 boom 爆炸伤害 · radius 半径 · fuse 引信(秒)。",
		"by_key 按弹种档位（NORMAL / PIERCING6 / DUMDUM …）改一批，by_id 按弹 id 改一种。",
	])
	var samples: Dictionary = {}
	for a in WeaponRegistry.all_ammo():
		var am := a as AmmoData
		var key := ItemTuning.ammo_tier_key(am.tier)
		if key == "":
			continue
		if not samples.has(key):
			samples[key] = am
			t.by_key[key] = _ammo_entry(am, true)
	for a in WeaponRegistry.all_ammo():
		var am := a as AmmoData
		var key := ItemTuning.ammo_tier_key(am.tier)
		if key == "" or not samples.has(key):
			continue
		var ref := samples[key] as AmmoData
		if _same(_ammo_entry(am, false), _ammo_entry(ref, false)):
			continue
		t.by_id[am.id] = _ammo_entry(am, true)
	_save(t, ItemTuning.AMMO)
	print("[gen_tuning] 子弹：%d 个档位，%d 种弹（%d 种单独覆盖）" % [
		t.by_key.size(), WeaponRegistry.all_ammo().size(), t.by_id.size()])


func _ammo_entry(a: AmmoData, with_note: bool) -> Dictionary:
	var out := {
		"dmg": a.damage_multiplier,
		"ap": a.armor_piercing,
		"brk": a.armor_break,
		"pen": a.penetrate,
		"speed": a.bullet_speed_multiplier,
		"range": a.range_multiplier,
		"scatter": a.scatter_multiplier,
	}
	# N-20 补齐：原作子弹常量的暴击 / 耐久消耗，以前只在代码里有、表里没有
	if a.crit_rate_gain != 0.0:
		out["cr"] = a.crit_rate_gain
	if a.crit_damage_factor_gain != 0.0:
		out["cdf"] = a.crit_damage_factor_gain
	if a.durability_cost != 0.0:
		out["dc"] = a.durability_cost
	if a.element_ratio != 0.0 or a.element_power != 0.0 or a.element != WeaponDefs.Element.NONE:
		out["er"] = a.element_ratio
		out["ep"] = a.element_power
		out["elem"] = _element_name(a.element)
	if a.bleed_chance != 0.0:
		out["bleed"] = a.bleed_chance
	if a.buff_chance != 0.0:
		out["buff"] = a.buff_chance
	for sm in a.modifiers:
		var m := sm as StatMod
		if m == null:
			continue
		match String(m.stat):
			"explosion_damage":
				out["boom"] = m.value
			"explosion_range":
				out["radius"] = m.value
			"fuse_time":
				out["fuse"] = m.value
	if with_note and a.description != "":
		out["note"] = a.description
	return out


func _element_name(e: int) -> String:
	for k in ItemTuning.ELEMENT_KEYS:
		if int(ItemTuning.ELEMENT_KEYS[k]) == e:
			return String(k)
	return "NONE"
