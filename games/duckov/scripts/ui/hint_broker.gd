extends RefCounted
class_name HintBroker
## 提示仲裁器 + 屏幕分区契约（docs/01_策划设计/UI布局重构_策划案_v1.md §5 §6）。
##
## 规矩很简单：任何键位 / 操作提示都不许自己画一行字，先向这里"注册请求",
## 再由唯一的绘制者按当前上下文取一条出来画。这样底部那条带子永远只有一个
## 所有者，不会出现两条提示互相压盖——之前是 hud.tscn 里一条硬编码长串、
## 背包 / 改枪 / 据点各一条、HUD 居中交互提示一条，六个人在同一条带子上写字。
##
## 用法：
##   HintBroker.register(&"inventory", HintBroker.Prio.CONTEXT, &"inventory", [...])
##   label.text = HintBroker.text(&"inventory", avail_width)
##   HintBroker.note(&"inventory.band", label.get_global_rect())

enum Prio {
	INTERACT = 0,   ## 单次交互（S6）。有内容时提示带降为精简档
	CONTEXT  = 1,   ## 当前模式的键位组（S4 主内容）
	AMBIENT  = 2,   ## 兜底的常驻精简键位
	TUTORIAL = 3,   ## 长帮助 / 教学，只在 H 键呼出时展开
}

## ---- 屏幕分区契约（相对视口，像素）。任何新 UI 必须声明自己占哪个槽位 ----
const S3_W := 300.0          ## S3 左下体征条
const S5_W := 320.0          ## S5 右下武器信息 / 载具面板
const BAND_GAP := 24.0       ## 槽位之间的安全间距
const BAND_H := 26.0         ## S4 提示带高度
const BAND_BOTTOM := 22.0    ## S4 距屏幕底
const MIN_WIDTH := 1024.0    ## 低于此宽度不再铺提示带，只留 S6
const FONT_SIZE := 15
const SEP := "   ·   "
const MORE := "H 更多操作"
const COMPACT_TOKENS := 3

static var _reqs: Array[Dictionary] = []
static var _seq := 0
static var _ctx: StringName = &"onfoot"
static var _interact: Dictionary = {}   ## owner -> {"text": String, "prio": int}
static var _notes: Dictionary = {}      ## owner -> Rect2（审计用）
## 长帮助展开开关：H 键切换，默认收起。
static var tutorial := false


# ---------------------------------------------------------------- 上下文

## 由 HUD 每帧写：onfoot / driving / flying / panel。面板自己那几条不用走这里，
## 它们直接按自己的 ctx 取文本（面板打开时 HUD 整层不画）。
static func set_context(ctx: StringName) -> void:
	_ctx = ctx


static func context() -> StringName:
	return _ctx


# ---------------------------------------------------------------- 注册

## 同一 owner + ctx 重复注册 = 覆盖，界面每次打开刷新 token 不用先清。
static func register(owner: StringName, prio: int, ctx: StringName,
		tokens: Array[String]) -> void:
	for i in _reqs.size():
		if (StringName(_reqs[i]["owner"]) == owner and StringName(_reqs[i]["ctx"]) == ctx
				and int(_reqs[i]["prio"]) == prio):
			_reqs[i] = _make(owner, prio, ctx, tokens, int(_reqs[i]["seq"]))
			return
	_reqs.append(_make(owner, prio, ctx, tokens, _seq))
	_seq += 1


static func unregister(owner: StringName) -> void:
	var keep: Array[Dictionary] = []
	for r in _reqs:
		if StringName(r["owner"]) != owner:
			keep.append(r)
	_reqs = keep


static func _make(owner: StringName, prio: int, ctx: StringName,
		tokens: Array[String], seq: int) -> Dictionary:
	return {"owner": owner, "prio": prio, "ctx": ctx, "tokens": tokens, "seq": seq}


## 布局探针 / 审计用（U-01）：当前登记的所有 note 矩形（owner -> Rect2）。
static func notes() -> Dictionary:
	return _notes


## 手柄提示变体（U-16）：给同 owner+prio+ctx 的键鼠 token 组配一份手柄文案。
## 接入手柄时提示带自动切到手柄组，拔掉回键鼠；键鼠组还没注册就先占位。
static func register_pad(owner: StringName, prio: int, ctx: StringName,
		tokens: Array[String]) -> void:
	for i in _reqs.size():
		if StringName(_reqs[i]["owner"]) == owner \
				and StringName(_reqs[i]["ctx"]) == ctx \
				and int(_reqs[i]["prio"]) == prio:
			_reqs[i]["pad"] = tokens
			return
	var empty: Array[String] = []
	var e := _make(owner, prio, ctx, empty, _seq)
	_seq += 1
	e["pad"] = tokens
	_reqs.append(e)


# ---------------------------------------------------------------- S6 交互提示

## 多个来源各写各的槽：player 每帧写（没东西就写空串），载具靠事件写，
## 取的时候挑优先级最高（数值最小）的非空那条，免得互相擦掉。
static func set_interact(owner: StringName, text: String, prio := 0) -> void:
	_interact[owner] = {"text": text, "prio": prio}


static func interact() -> String:
	var best := ""
	var best_prio := 1 << 30
	for k in _interact.keys():
		var e: Dictionary = _interact[k]
		var t := String(e["text"])
		if t == "":
			continue
		if int(e["prio"]) < best_prio:
			best_prio = int(e["prio"])
			best = t
	return best


# ---------------------------------------------------------------- 几何

## S4 提示带：左边让开体征条，右边让开武器信息，底部贴边。
static func band_rect(vp_size: Vector2) -> Rect2:
	var x0 := S3_W + BAND_GAP
	var x1 := vp_size.x - S5_W - BAND_GAP
	return Rect2(x0, vp_size.y - BAND_BOTTOM - BAND_H, maxf(x1 - x0, 0.0), BAND_H)


## 窄于 MIN_WIDTH 时整条带子隐藏，只留 S6 —— 挤成两行不如不显示。
static func band_visible(vp_size: Vector2) -> bool:
	return vp_size.x >= MIN_WIDTH


# ---------------------------------------------------------------- 取文本

## 取 ctx 下优先级最高的那条请求，按可用宽度逐 token 截断（不再靠固定 offset 猜）。
static func text(ctx: StringName, avail_w: float) -> String:
	return _fit(tokens_for(ctx), avail_w)


## 截断策略由排版决定：底部提示带压缩，徒步右侧的纵向提示保留各行。
static func tokens_for(ctx: StringName, compact_hint := true) -> Array[String]:
	var best := {}
	var best_prio := 1 << 30
	var best_seq := 1 << 30
	for r in _reqs:
		if StringName(r["ctx"]) != ctx:
			continue
		var p := int(r["prio"])
		var s := int(r["seq"])
		if p < best_prio or (p == best_prio and s < best_seq):
			best = r
			best_prio = p
			best_seq = s
	if best.is_empty():
		return []
	# U-16：有手柄接入手柄 token 组，没有就键鼠组
	var use_pad := Input.get_connected_joypads().size() > 0
	var src: Array = best["pad"] if use_pad and best.has("pad") \
		else best["tokens"]
	var tokens: Array[String] = []
	for t in src:
		tokens.append(str(t))
	# H 展开态（长帮助）：同 ctx 的教学组替换常规组；没注册教学组就不变
	if tutorial:
		var tut := _tutorial_tokens(ctx)
		if not tut.is_empty():
			tokens = tut
	if (compact_hint and best_prio == Prio.CONTEXT and interact() != ""
			and tokens.size() > COMPACT_TOKENS and not UiGuard.mouse_taken()):
		var compact: Array[String] = []
		for i in mini(tokens.size(), COMPACT_TOKENS):
			compact.append(tokens[i])
		compact.append(MORE)
		tokens = compact
	return tokens


## 逐 token 累加实际字宽（CJK / 拉丁混排下按字符数估会差很远），超了就折成
## "H 更多操作"，把长帮助推给 H 键。
##
## 注意 `MORE` 自己也要占宽度：先挑出塞得下的 token，再回头试"… + H 更多操作"，
## 试不进去就再吐掉一个 token，直到整行（含提示）真的在 avail_w 以内。
## 之前是"超了就直接拼 MORE"，结果拼完那行反而比可用宽度还宽，
## 又压回右边的槽位上。
static func _fit(tokens: Array[String], avail_w: float) -> String:
	if tokens.is_empty():
		return ""
	var font := DuckovSkin.THEME.default_font
	if font == null or avail_w <= 0.0:
		return _join(tokens)
	var chosen: Array[String] = []
	for t in tokens:
		var cand := chosen.duplicate()
		cand.append(t)
		if _w(font, _join(cand)) > avail_w:
			break
		chosen = cand
	if chosen.size() >= tokens.size():
		return _join(chosen)
	# 还有没塞进去的 token：尾巴换成 MORE，塞不下就继续吐 token。
	while not chosen.is_empty():
		var s := _join(chosen)
		var with_more := (s + SEP + MORE) if s != "" else MORE
		if _w(font, with_more) <= avail_w:
			return with_more
		chosen.remove_at(chosen.size() - 1)
	return MORE if _w(font, MORE) <= avail_w else ""


static func _join(parts: Array[String]) -> String:
	var s := ""
	for p in parts:
		s = p if s == "" else s + SEP + p
	return s


static func _w(font: Font, s: String) -> float:
	return font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x


## 面板自己画提示带时要用的：一行字到底多宽。登记矩形得按真实字宽来，
## 不能直接用容器宽度（容器铺满整行会把右边的槽位也算成重叠）。
static func measure(s: String, font_size := FONT_SIZE) -> float:
	if s == "":
		return 0.0
	var font := DuckovSkin.THEME.default_font
	if font == null:
		return 0.0
	return font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x


## 长帮助（TUTORIAL）：同 ctx 下所有教学 token 拼起来，收起时返回空串。
static func tutorial_text(ctx: StringName) -> String:
	if not tutorial:
		return ""
	var parts := _tutorial_tokens(ctx)
	return SEP.join(parts) if not parts.is_empty() else ""


static func _tutorial_tokens(ctx: StringName) -> Array[String]:
	var parts: Array[String] = []
	for r in _reqs:
		if StringName(r["ctx"]) != ctx or int(r["prio"]) != Prio.TUTORIAL:
			continue
		for t in (r["tokens"] as Array[String]):
			parts.append(t)
	return parts


static func toggle_tutorial() -> bool:
	tutorial = not tutorial
	return tutorial


# ---------------------------------------------------------------- 重叠自检

## 每个绘制者把自己实际画出来的矩形报上来。同 owner 覆盖写，不会攒旧值。
static func note(owner: StringName, rect: Rect2) -> void:
	_notes[owner] = rect


static func clear_note(owner: StringName) -> void:
	_notes.erase(owner)


static func clear_notes() -> void:
	_notes.clear()


static func note_count() -> int:
	return _notes.size()


## 两两求交，返回所有相交的矩形对。空数组 = 无重叠（验收口径见 §9）。
static func audit_conflicts() -> Array[String]:
	var out: Array[String] = []
	var keys := _notes.keys()
	for i in keys.size():
		for j in range(i + 1, keys.size()):
			var ra := _notes[keys[i]] as Rect2
			var rb := _notes[keys[j]] as Rect2
			if ra.size.x <= 0.0 or ra.size.y <= 0.0 or rb.size.x <= 0.0 or rb.size.y <= 0.0:
				continue
			if ra.intersects(rb):
				out.append("%s ↔ %s  %s / %s" % [
					String(keys[i]), String(keys[j]), ra, rb])
	return out


## 把当前登记的矩形原样列出来，审计脚本用来自查几何（谁占了哪块）。
static func audit_dump() -> Array[String]:
	var out: Array[String] = []
	for k in _notes.keys():
		out.append("%s  %s" % [String(k), str(_notes[k])])
	out.sort()
	return out
