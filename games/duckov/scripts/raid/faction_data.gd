class_name FactionData
extends Resource
## 阵营表（`data/faction.tres`）。S9 · SYS.1b · S-35。
##
## 只有三样东西：有哪些阵营、谁跟谁敌对（伤害豁免矩阵）、每个阵营的安全区在哪。
## **换阵营配置不用改代码** —— 加一个阵营 = 在 `factions` 里加一个名字，
## 在 `hostile_pairs` 里补几条敌对关系，在 `safe_zone` 里给它一个圆。
##
## 敌对关系是**对称**的：写 `ally>enemy` 就等于 `enemy>ally`，不必写两遍
## （`FactionDefs.is_hostile()` 两个方向都查）。
## 己方 / 敌方之间是"竞争非战争"：能抢核心、能截胡，但本版不做玩家对玩家的
## 直接战争结算 —— 关系只用来决定**能不能造成伤害**，不决定胜负。

## 阵营 id 列表。顺序 = 面板 / 地图上的显示顺序。
@export var factions: Array[String] = ["ally", "enemy", "rust"]
## 阵营 id -> 显示名
@export var display_name: Dictionary = {}
## 敌对关系，写法 "a>b"（对称）。不在这个数组里的组合 = 互相不伤害。
@export var hostile_pairs: Array[String] = []
## 阵营 id -> 安全区圆 {"x": 圆心 X, "z": 圆心 Z, "r": 半径 m}。
## 没给圆的阵营没有安全区，也就无从"送达判胜"。
@export var safe_zone: Dictionary = {}


func name_of(faction: String) -> String:
	return str(display_name.get(faction, faction))


func circle_of(faction: String) -> Dictionary:
	var c := safe_zone.get(faction, {}) as Dictionary
	if c.is_empty():
		return {}
	return {
		"x": float(c.get("x", 0.0)),
		"z": float(c.get("z", 0.0)),
		"r": float(c.get("r", 0.0)),
	}


func has_circle(faction: String) -> bool:
	var c := circle_of(faction)
	return not c.is_empty() and float(c.get("r", 0.0)) > 0.0


## 两个阵营敌对吗（对称）。空 id（环境 / 无人认领的伤害源）一律不算敌对。
func hostile(a: String, b: String) -> bool:
	if a == "" or b == "" or a == b:
		return false
	for p in hostile_pairs:
		var s := str(p)
		var i := s.find(">")
		if i < 0:
			continue
		var left := s.substr(0, i)
		var right := s.substr(i + 1)
		if (left == a and right == b) or (left == b and right == a):
			return true
	return false
