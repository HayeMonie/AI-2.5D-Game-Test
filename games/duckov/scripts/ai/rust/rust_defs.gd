class_name RustDefs
extends RefCounted
## 锈潮（敌人系统）配表。数值与规则来自
## `docs/01_策划设计/WorldX_敌人系统_策划案_v1.md`（v1 · 2026-10-19）。
##
## 分两层：
##   1) 下面这些 const = **策划案基线**（代码里的出厂值）；
##   2) `data/tuning/rust.tres` = 数值编辑器（底部面板"数值配置"→ 锈潮敌人）写的覆盖层，
##      运行时盖在基线上。
##
## 取值一律走 `num()` / `int_num()` / `noise_of()` / `weights_of()` / `part_hp()`，
## **不要直接读 const** —— 直接读 const 的话在编辑器里改了数也不会生效。
## `boot()` 把两层并成一份运行时字典；改完配置点"保存 + 应用到数据"就会重跑它，
## 因为 `num()` 每次都读运行时字典，场上单位下一次决策就吃到新值。
##
## 文档里标 `[待调]` 的在这里也标了；结构性常量（比如"屠夫必须慢于车"）
## 在注释里写明理由，别乱动。

# ---------------------------------------------------------------- 配置分组
## 编辑器左边列出的分组名。每个分组 = `rust.tres` 里的一条 `by_key`。
const GROUPS: Array[String] = [
	"swarm", "gnawer", "butcher", "husk",
	"weights_swarm", "weights_gnawer", "weights_butcher", "weights_husk",
	"vehicle", "threat", "zone",
	"noise_crouch", "noise_walk", "noise_run",
	"noise_vehicle_idle", "noise_vehicle_move",
	"noise_pistol", "noise_rifle", "noise_rifle_silenced",
	"noise_explosion", "noise_dismantle", "noise_turret_fire",
	"rust_downstream",
	"corpse",
	"fog",
	"producer",
	"defense",
	"core",
]

# ---------------------------------------------------------------- 噪音排放表（§2.2）
## 每次行为产生一个噪音事件：三通道强度 + 有效半径 + POI 衰减时长。
## 衰减时长按峰值强度加权：脚步 10 s、枪声 20 s、爆炸 45 s（文档 §2.3）。
const NOISE := {
	"crouch":        {"shake": 1.0,  "heat": 1.0,  "radio": 0.0, "radius": 8.0,   "decay": 10.0},
	"walk":          {"shake": 3.0,  "heat": 1.0,  "radio": 0.0, "radius": 20.0,  "decay": 10.0},
	"run":           {"shake": 6.0,  "heat": 2.0,  "radio": 0.0, "radius": 35.0,  "decay": 10.0},
	"vehicle_idle":  {"shake": 5.0,  "heat": 8.0,  "radio": 1.0, "radius": 45.0,  "decay": 20.0},
	"vehicle_move":  {"shake": 12.0, "heat": 10.0, "radio": 1.0, "radius": 90.0,  "decay": 20.0},
	"pistol":        {"shake": 4.0,  "heat": 2.0,  "radio": 5.0, "radius": 60.0,  "decay": 20.0},
	"rifle":         {"shake": 8.0,  "heat": 4.0,  "radio": 9.0, "radius": 150.0, "decay": 20.0},
	"rifle_silenced":{"shake": 3.0,  "heat": 2.0,  "radio": 2.0, "radius": 45.0,  "decay": 15.0},
	"explosion":     {"shake": 20.0, "heat": 12.0, "radio": 6.0, "radius": 250.0, "decay": 45.0},
	# AID.2 / A-08：打碎玻璃。尖锐但传不远，锈潮的震动通道几乎听不到 [待调：对拍原作 SoundManager]
	"glass":         {"shake": 1.0,  "heat": 0.0,  "radio": 4.0, "radius": 25.0,  "decay": 12.0},
	# 工程域拆设备：文档 §9.1 明确"干活必然招怪"是设计不是 bug
	"dismantle":     {"shake": 15.0, "heat": 6.0,  "radio": 4.0, "radius": 180.0, "decay": 30.0},
	# 炮塔开火：介于步枪（150 m）与手枪（60 m）之间 —— 它很响，但不像步枪那样
	# 半个图都听得见。炮塔是"区域拒止"，不是全图警报（策划案 §6）。
	"turret_fire":   {"shake": 8.0, "heat": 5.0, "radio": 3.0, "radius": 120.0, "decay": 20.0},
}

# ---------------------------------------------------------------- 目标权重（§2.4）
## 顺序：Vector3(震动, 热源, 无线电)。文档的原表是 (W_heat, W_shake, W_radio)，
## 这里统一成"三通道按同一个顺序"以免记混：调用处永远是 (shake, heat, radio)。
## 一辆行驶的车：12×1.5 + 10×3.0 = 48；一个奔跑的人：6×1.5 + 2×3.0 = 15 —— 车是人
## 的三倍多，于是屠夫在两者之间永远选车。这不是硬规则"只打车"，而是权重算出来的。
const BASE_WEIGHTS := {
	"swarm": Vector3(1.0, 1.0, 0.6),
	# 恒为 0：啃食者根本不读玩家产生的 POI（文档 §2.4 / §4.3）
	"gnawer": Vector3(0.0, 0.0, 0.0),
	"butcher": Vector3(1.5, 3.0, 0.3),
	# 锈行者：偏震动、热源次之，再叠一条 heat 上限过滤（见 HUSK.heat_ceiling）
	"husk": Vector3(1.2, 0.9, 0.1),
}

# ---------------------------------------------------------------- 蜂群（§3）
const SWARM := {
	"cluster_min": 8, "cluster_max": 12,      # [待调] 一簇 8~12 只（§3：成群才有压迫感，再多就糊成一坨）
	"brain_hz": 2.0,                          # [待调] 一簇只有一个决策脑
	"speed_patrol": 1.6, "speed_alert": 2.4, "speed_converge": 4.2,
	# 置信度（这里用加权分）阈值：< ALERT 不理会，≥ ALERT 缓慢靠，≥ CONVERGE 全簇扑上来。
	# 步行 4.0 → 只到警戒；奔跑 8.0 / 步枪 17.4 → 直接汇聚。
	"alert_score": 3.0, "converge_score": 7.0,
	"contact": 1.5,                           # 接触距离（个体撕咬）
	"bite_damage": 4.0, "bite_interval": 0.8, "bite_rust": 6.0,
	"search_time": 30.0,                      # [待调] 扑空后在更大范围里乱找
	"unit_hp": 12.0,                          # 单只极脆
}

# ---------------------------------------------------------------- 啃食者（§4）
const GNAWER := {
	"speed": 2.5,                             # [待调] 明显慢于玩家（4.5 m/s）——你追得上它
	"dismantle_corpse": 45.0,                 # [待调] 这是玩家的反应窗口（文档 §12.2）
	"dismantle_wreck": 30.0,                  # [待调]
	"carry_speed": 2.2,
	"hp": 220.0,                              # 血厚，但有弱点部位
	"weak_mult": 3.0,                         # 打拆解臂关节的快速解法（§4.2）
	"reach": 2.2,
}

# ---------------------------------------------------------------- 尸体与掉落（S5）
## 拆解耗时（尸体 45 s / 残骸 30 s）**是全游戏最重要的单点数值**（文档 §12.2）：
## 它就是队友抢回装备的窗口。原来写在 `GNAWER` 组里，挪到 `corpse` 组是为了让
## 这个窗口有自己的旋钮 —— 调它不该牵动啃食者的其它数值。GNAWER 里同名的两条
## 留着当兜底（`gnawer._dismantle_time_of` 的默认值），数值保持一致。
const BASE_CORPSE := {
	"dismantle_corpse": 45.0,        # [待调] 玩家的反应窗口（§12.2）
	"dismantle_wreck": 30.0,         # [待调]
	"loot_range": 2.5,               # 多近能搜
	"loot_time": 1.2,                # 搜一次多久（本步只留取值位，搜尸交互归医疗域）
	"drop_corpse_ttl": 600.0,        # 尸体在地上躺多久（没被吃 / 没被搜）
	"rust_unit_drop_chance": 0.35,   # 锈潮单位死亡留下残骸的概率
	"serial_visible": 1.0,           # 枪械序号是否显示（表现层开关，本步只通数据）
}

# ---------------------------------------------------------------- 屠夫（§5）
const BUTCHER := {
	# 结构性：屠夫必须追不上直线上全速行驶的车，否则"开车"没有解法、驾驶域直接废掉。
	# 文档给的 8.5 m/s 是配 15~25 m/s 的车；本项目六档车是 6.75~11.25 m/s，
	# 所以按比例压到 5.0 —— 比最慢的装甲运兵车（6.75）还慢一截。
	"speed": 5.0,
	"lock_score": 20.0,                       # 只有高热源（车 48 / 爆炸 68）够得着
	"lose_heat_sec": 15.0,                    # [待调] §5.4-3 甩脱判定
	"flip_min": 25.0, "flip_max": 40.0,       # [待调] 单次掀车对随机部件伤害
	"flip_interval": 2.2,
	"contact": 3.0,
	"hp": 420.0,
	"melee_damage": 18.0, "melee_interval": 1.2,  # 对徒步玩家只在极近距离（§5.2）
}

# ---------------------------------------------------------------- 锈行者（锈行者策划案 §6）
## 上游《策划案》约束 B 里"不追活人（一个例外）"的那个例外：它是全场唯一会朝活人
## 走过来的单位，但追的是"持续的人形信号"，不是"你"。
const HUSK := {
	# 结构性：必须慢于玩家奔跑（4.5 × 1.35 = 6.075），且快于啃食者（2.5）。
	# 于是"跑"永远是解法，"停下来"永远是风险 —— 这条是它的设计意图，别乱改。
	"speed": 3.9,
	"speed_patrol": 1.4, "speed_notice": 2.6, "speed_crawl": 0.9,
	"hits_needed": 3,          # [待调] 同一个位置连续刷新几次才盯上
	"heat_ceiling": 6.0,       # 超过则丢弃该 POI（车 heat 10 / 爆炸 12 均超）
	"perception_range": 90.0,
	"lose_time": 6.0,          # [待调] POI 断供多久放弃
	"follow_min": 3.0, "follow_max": 6.0,
	"lunge_range": 3.5, "lunge_time": 0.45, "lunge_cooldown": 2.6, "lunge_whiff": 0.8,
	"grab_time": 1.2, "grab_damage": 6.0, "grab_interval": 1.4, "grab_rust": 10.0,
	"grab_move_mult": 0.55,
	"hp": 160.0,               # 单独一只好打，但打它 = 开枪 = 招蜂群
	"weak_mult": 2.5,          # 接缝（颈/腰）弱点
	"crawl_hp_ratio": 0.35,    # 低于此比例首次断腿转爬行
}

# ---------------------------------------------------------------- 载具部件（§5.3）
## 屠夫不直接摧毁载具，它拆部件；部件 HP 归零则该部件失效。
const BASE_VEHICLE := {
	"tire_hp": 60.0,           # 失效：最高速大幅下降 → 屠夫就追得上了
	"engine_hp": 120.0,        # 失效：加速与极速下降
	"armor_hp": 200.0,         # 失效：扛伤能力下降
	"tire_speed_mult": 0.45,
	"engine_speed_mult": 0.70,
	"engine_accel_mult": 0.50,
	"armor_damage_mult": 1.8,
}

# ---------------------------------------------------------------- 威胁预算（§7.3）
## 单位/设备的威胁值成本 + 各分区的预算 + 密度系数范围。
## 现在只是存着（产线 / 分区系统还没落地，没有消费者），先能在编辑器里调。
const BASE_THREAT := {
	"swarm": 20.0, "gnawer": 30.0, "butcher": 45.0, "husk": 35.0, "turret": 25.0,
	"zone_resource": 140.0, "zone_energy": 160.0, "zone_city": 200.0,
	"density_min": 0.6, "density_max": 1.4,
}

# ---------------------------------------------------------------- 分区（S1 / 设定 §6.2）
## 分区组只放"今天写死在代码里、将来要调"的那一个数。
## 三个分区的威胁预算**不在这里重复建** —— 沿用 `threat` 组的 `zone_*`，
## `ZoneMap.budget_of()` 去那儿读，否则同一个数会有两个旋钮、改了一个不生效。
const BASE_ZONE := {
	"wander_margin": 0.7,      # 游走点在分区半径的多少比例内（今天写死在 rust_unit.gd 里）
	"lod_dist": 160.0,         # 离玩家超过这么远就"只留位置"（§11.3 LOD，见 rust_unit._tick_lod）
}
# ---------------------------------------------------------------- 产出设备（S4 / 设定 §6.2）
## 资源区那台"自组装产线"。它是推进链上第一个"拆掉有后果"的东西（§1）：
## 拆光资源区的设备 = 全图断供 = 野战单位不再补簇。
## 设备血量就是"拆一台要多久"，本步只能挨枪（工程域的快拆还没来），所以标 [待调]。
const BASE_PRODUCER := {
	"hp_resource": 300.0,     # [待调] 资源区设备血量（拆一台要多久）
	"hp_energy": 420.0,       # [待调] 能源区设备血量（本步只记账，没有消费者）
	"respawn_base": 45.0,     # [待调] 预算**满**时的补簇间隔 秒 —— §14-9
	"respawn_min": 8.0,       # 再空也不会比这更快（防刷，约束 A 的数量侧防线）
	"initial_clusters": 3,    # 开局各分区一共摆几簇蜂群（由 RustSpawner.seed_initial() 消费）
	"initial_producers": 3,   # 资源区开局摆几台设备（§8 手工验收要连拆三台）
	"initial_energy": 2,      # 能源区开局摆几台能源设施（S7：拆光 = 防御设备全灭）
	"max_clusters": 12,       # 全场（四个分区合计）由补簇管线维持的簇数上限，见 RustSpawner.at_capacity()
	"dismantle_noise": 15.0,  # [待调] 拆设备 / 挨打时的噪音**倍率**，叠在 NOISE.dismantle 上
}

# ---------------------------------------------------------------- 防御设备（S7 / 策划案 §6）
## 三种设备共用"能源区供能"这一个开关（§6 设计要点）：能源区设施被拆光 →
## `ZoneMap.energy_cut` = true → 炮塔不开火、护盾不加层、干扰器不干扰。
## 于是设定 §6.2-3"花两分钟拆能源区，主城攻坚难度断崖下降"是字面成立的 ——
## 不是难度系数微调，是**一整类敌人同时消失**。
##
## BUG-114/115/116：炮塔 / 护盾 / 干扰器在正式对局暂时下线；代码资产保留、
## 重新设计后加回。恢复开关只需把 `DEFENSE_SPAWN_ENABLED` 改成 true：
## `boot()` 会把下面三个开局数填回 `LEGACY_DEFENSE_COUNTS`，`rust_field.gd`
## 的 `_place_defense()` 也会继续走原生成链。不要删 `rust_defense.gd/.tscn`、
## `DEFENSE_SCENE` 或 `_place_defense()` 的摆放代码。
const DEFENSE_SPAWN_ENABLED := false
const LEGACY_DEFENSE_COUNTS := {
	"initial_turrets": 3,
	"initial_shields": 1,
	"initial_jammers": 1,
}
##
## 炮塔的射界是**固定**的（不是全向炮塔）：`turret_arc` 度的扇区，超出扇区它
## 只能转到边缘干瞪眼 —— 这正是"区域拒止，逼你绕或拆"里那个"绕"字。
const BASE_DEFENSE := {
	"hp_turret": 260.0,       # [待调] 拆一座炮塔要多久（比产出设备 300 略脆：它更烦）
	"hp_shield": 200.0,       # [待调] 护盾发生器：先拆它，其它设备才恢复正常血量
	"hp_jammer": 180.0,       # [待调] 干扰器最脆 —— 它不直接伤人，只是让你难受
	"turret_range": 45.0,     # [待调] 射程 m。比玩家步枪的有效交战距离短，绕得过去
	"turret_arc": 120.0,      # [待调] 固定射界（度）：左右各 60°
	"turret_turn": 90.0,      # [待调] 炮塔转速 度/秒：慢到你能从它正面跑到侧面
	"turret_aim_tol": 12.0,   # 枪口对准到多少度以内才真的开火
	"turret_lock": 0.6,       # [待调] 持续锁定多久才开第一枪（给你反应窗口）
	"turret_interval": 0.9,   # [待调] 两发之间
	"turret_damage": 12.0,    # [待调] 单发伤害：疼，但挨三发还能跑掉
	"turret_score": 3.0,      # 震动锁定的加权分阈值（跟蜂群的 alert_score 同一套分）
	"shield_radius": 34.0,    # [待调] 护盾覆盖半径 m
	"shield_mult": 0.5,       # [待调] 有护盾层时受到的伤害倍率（拆设备变慢一半）
	"jammer_radius": 70.0,    # [待调] 干扰半径 m
	"initial_turrets": 0,     # 正式对局下线；一键恢复开关见 DEFENSE_SPAWN_ENABLED
	"initial_shields": 0,     # 正式对局下线；一键恢复开关见 DEFENSE_SPAWN_ENABLED
	"initial_jammers": 0,     # 正式对局下线；一键恢复开关见 DEFENSE_SPAWN_ENABLED
	"dismantle_noise": 15.0,  # 同产出设备：挨打 / 被拆的噪音倍率
}

# ---------------------------------------------------------------- 能源核心（S7 / 设定 §6.5）
## 主城那台装置被拆 → 核心掉在地上 → 谁捡到谁被全图广播 + 被拖慢（§6.5 三条）。
## 血量按"多支队伍一起打也要打一阵"给：1200 是产出设备（300）的四倍。
## **运回安全区判胜负 / 阵营 / 联网 = 阶段 2**（S9），本步只做"掉落 → 携带 → 可被截胡"。
const BASE_CORE := {
	"hp": 1200.0,             # [待调] 主城核心装置血量
	"foot_mult": 0.6,         # [待调] 携带者徒步速度倍率（§6.5"核心会拖慢你"）
	"pickup_range": 2.8,      # 走多近算捡到
	"loot_count": 3,          # [待调] 主城掉的**多个**核心级战利品（§7.4 攻坚独立收益）
	"loot_min_quality": 3,    # 战利品至少这个品质（ItemDefs.Quality，3 = 稀有起步）
	"dismantle_noise": 15.0,  # 挨打的噪音倍率
	"garrison": 2,            # 主城开局摆几簇守军（补簇管线复用，见 RustSpawner）
}

# ---------------------------------------------------------------- 锈蚀下游（S3）
## 锈蚀值读出来之后驱动的三条线：卡壳 / 噪音放大 / 维修费（S3 §3）。
## 上游 §5-③ 只给了"惩罚分级"的方向，没给率，所以三个率都标 [待调]
## （敌人文档 §14-6 只问了"能不能被工程清除"，也没给率）。换算见 RustRepair。
const BASE_RUST_DOWNSTREAM := {
	"jam_base": 0.0,               # 锈蚀为 0 时的卡壳率（正常枪不该卡）
	"jam_max": 0.30,               # [待调] 锈蚀满时的卡壳率
	"fog_jam": 0.15,               # [待调] 雾浓度 1.0 时额外叠多少卡壳
	"jam_cooldown": 0.6,           # 卡壳硬直 秒（比空仓 0.25 长：卡壳要够烦）
	"noise_rust_mult": 0.8,        # 锈蚀满时噪音强度放大到 1.8 倍
	"rust_wear": 2.0,              # 每次卡壳扣多少武器耐久
	"repair_cost_per_pct": 1.0,    # [待调] 每缺 1% 耐久 = 原价的百分之几
	"repair_rust_surcharge": 0.5,  # [待调] 锈蚀比例对维修费的加价系数
	"clean_rust_per_action": 25.0, # 工程一次除锈清多少点
	# 锈肺（上游 §4.1 的"吸入得锈肺"）是**环境病**，需要 Vitals 之外的病态系统。
	# 本步只留取值位，实装等敌人文档 §4.6 的医疗域（S3 §10）。
	"fog_lung": 0.0,
}

# ---------------------------------------------------------------- 锈雾（S2 / 设定 §4.1）
## 一团会飘的纯 debuff 云：**不召唤单位、不影响任何刷新**。
## 这两条红线由 rust_test 的第 10 / 11 项守着，理由见移植说明 §1 ——
## 锈雾一旦与"产兵"或"产货"挂钩，它就会从"要绕开的危险"退化成"要蹲守的资源点"。
const BASE_FOG := {
	"radius": 90.0,              # 单团半径 m（约等于今天 enemy_test 的分区半径量级）
	# 漂移速度 m/s —— 结构性：必须慢于玩家步行（4.5），你永远跑得掉。
	# 提过一次：0.8 时一分钟只走 48 m、横穿全图要 14 分钟，一局里等于不动，
	# hot cue "它在动" 的那半句根本读不出来（上游 §4.1）。3.2 是仍明显慢于
	# 步行（71%）又能横穿全图（3.5 分钟）的折中。
	"drift_speed": 3.2,
	"rust_per_sec": 0.35,        # 浓度 1.0 下每秒加多少锈蚀（约 4.8 分钟满）
	"comm_cut": 0.35,            # 浓度超过这个就断通讯（小地图不画 marker）
	"path_samples": 16,          # 穿雾系数的采样点数（经济 §7 S4）
	# 夜视失效：项目当前没有夜视系统，**未实装**。这里只留取值位（§9），
	# 等夜视落地才有调用方 —— 不要假装做了。
	"night_vision_cut": 0.35,
	# 导线草（S2b，见移植说明 §8）
	"wire_grow_rate": 0.020,     # 雾经过时每秒累积多少"生长量"
	"wire_decay_rate": 0.004,    # 雾走后每秒衰退多少
	"wire_speed_mult": 0.55,     # 长满的导线草把载具极速打到多少
	"wire_foot_mult": 0.75,      # 对徒步的减速（比车轻：导线草主要缠轮子）
}

# ---------------------------------------------------------------- 运行时取值
static var _runtime: Dictionary = {}
static var _booted := false


## 把"代码基线 + 配置覆盖"并成一份运行时字典。改完配置重跑一次即可。
static func boot() -> void:
	_runtime.clear()
	var t := RustTuning.table()
	for g in GROUPS:
		var name := str(g)
		var merged := base_group(name).duplicate()
		var over := (t.by_key.get(name, {}) as Dictionary)
		for k in over:
			merged[k] = over[k]
		_runtime[name] = merged
	# 开局防御设备是本次下线决策的硬门：代码基线、rust.tres 覆盖层、编辑器热改
	# 三条路都在这里收口。开关打开时恢复旧生成数量，供重新设计后的回归使用。
	var defense_group := _runtime.get("defense", {}) as Dictionary
	for key in LEGACY_DEFENSE_COUNTS:
		defense_group[key] = int(LEGACY_DEFENSE_COUNTS[key]) if DEFENSE_SPAWN_ENABLED else 0
	_runtime["defense"] = defense_group
	_booted = true


## 正式对局是否允许生成炮塔 / 护盾 / 干扰器。
static func defense_spawn_enabled() -> bool:
	return DEFENSE_SPAWN_ENABLED


## 某个分组的"策划案基线"（不含编辑器覆盖）。编辑器列可填字段时用它。
static func base_group(group: String) -> Dictionary:
	match group:
		"swarm":
			return SWARM
		"gnawer":
			return GNAWER
		"butcher":
			return BUTCHER
		"husk":
			return HUSK
		"vehicle":
			return BASE_VEHICLE
		"threat":
			return BASE_THREAT
		"zone":
			return BASE_ZONE
		"corpse":
			return BASE_CORPSE
		"rust_downstream":
			return BASE_RUST_DOWNSTREAM
		"fog":
			return BASE_FOG
		"producer":
			return BASE_PRODUCER
		"defense":
			return BASE_DEFENSE
		"core":
			return BASE_CORE
		"weights_swarm", "weights_gnawer", "weights_butcher", "weights_husk":
			var v := BASE_WEIGHTS.get(group.substr(8), Vector3.ZERO) as Vector3
			return {"shake": v.x, "heat": v.y, "radio": v.z}
		_:
			if group.begins_with("noise_"):
				return NOISE.get(group.substr(6), {}) as Dictionary
			return {}


static func _group(group: String) -> Dictionary:
	if not _booted:
		boot()
	return _runtime.get(group, {}) as Dictionary


## 取一个数值。第一个参数是分组（编辑器里的条目名），第二个是字段名。
static func num(group: String, key: String, fallback := 0.0) -> float:
	return float(_group(group).get(key, fallback))


static func int_num(group: String, key: String, fallback := 0) -> int:
	return int(num(group, key, float(fallback)))


## 三条感知通道的权重，顺序 Vector3(震动, 热源, 无线电)
static func weights_of(which: String) -> Vector3:
	var d := _group("weights_" + which)
	return Vector3(float(d.get("shake", 0.0)), float(d.get("heat", 0.0)),
		float(d.get("radio", 0.0)))


## 一条噪音排放（shake / heat / radio / radius / decay）
static func noise_of(behavior: String) -> Dictionary:
	return _group("noise_" + behavior)


## 载具部件名。顺序也是 `damage_random_part()` 随机时的候选顺序。
static func part_names() -> Array[String]:
	return ["tire", "engine", "armor"]


static func part_hp(part: String) -> float:
	return num("vehicle", part + "_hp")


static func threat(key: String) -> float:
	return num("threat", key)


## 当前生效值（给自检 / 调试看：和基线差多少）
static func effective(group: String) -> Dictionary:
	return _group(group).duplicate()


## 加权分 = 震动×W + 热源×W + 无线电×W（权重与目标强度按同一个通道顺序相乘）
static func score(n: Dictionary, w: Vector3) -> float:
	return float(n.get("shake", 0.0)) * w.x \
		+ float(n.get("heat", 0.0)) * w.y \
		+ float(n.get("radio", 0.0)) * w.z


## 枪械类别 → 噪音行为（文档 §2.2 只有手枪 / 步枪 / 消音步枪三档）
static func gun_noise(gun_type: int, silenced := false) -> String:
	if gun_type == WeaponDefs.GunType.MELEE:
		return ""
	if gun_type == WeaponDefs.GunType.PISTOL or gun_type == WeaponDefs.GunType.MAGNUM:
		return "pistol"
	return "rifle_silenced" if silenced else "rifle"
