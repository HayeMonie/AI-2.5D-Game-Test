class_name CaliberData
extends Resource
## 弹药口径（弹药族）。对应逃离鸭科夫里 `Item_Bullet_<CALIBER>_*` 的前缀：
## AR 步枪弹 / BR(L) 重型弹 / SMG(S) 小口径弹 / MAG 反器材弹 / SNP 狙击弹 /
## PST 手枪弹 / SHT 霰弹 / ARR 箭矢 / ROCKET 火箭弹 / FLAME 燃料 / ENERGY 能量。
##
## 口径决定"这一族子弹"的弹速 / 射程 / 伤害基准，弹种等级再在上面叠倍率。

@export var id := ""
@export var display_name := "口径"
@export var short_name := "口径"
@export var description := ""

@export_group("基准弹道")
## 这一族子弹的弹速基准（米/秒）
@export var base_bullet_speed := 90.0
## 有效射程基准（米）
@export var base_range := 40.0
## 超距伤害系数基准
@export var base_dmg_over_distance := 0.65
## 弹丸寿命基准（秒）
@export var base_bullet_life := 1.6
## 弹丸颜色（曳光）
@export var bullet_color := Color(1.0, 0.86, 0.42)
## 弹丸模型缩放
@export var bullet_scale := 1.0
## 曳光拉长倍数
@export var bullet_trail_length := 3.0

@export_group("堆叠")
## 一格堆叠多少发
@export var stack_size := 60
## 单发基准价值（商店/经济系统用）
@export var base_value := 5


func full_name(tier_name: String) -> String:
	return "%s-%s" % [short_name, tier_name]


## BUG.30R ｜ UI 展示用的具体口径。description 是策划真值；旧资源没有填写时
## 退回比 short_name 更详细的 display_name，最后才用简称。
func detail_name() -> String:
	var detail := description.strip_edges()
	if detail != "":
		return detail
	var full := display_name.strip_edges()
	if full != "" and full != short_name:
		return full
	return short_name.strip_edges()
