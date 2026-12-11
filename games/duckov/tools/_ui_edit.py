# -*- coding: utf-8 -*-
"""UI 布局重构收尾：把 HUD 的 S5 武器信息槽钉死在契约宽度内，并给审计脚本加分辨率开关。

用脚本改而不是手改 tscn/gd，是因为这些文件是 UTF-8 中文注释，控制台读回来会乱码，
按 ASCII 锚点做替换才不会改错位置。
"""
import io, re, sys

ROOT = r"D:\GodotProject\warducks"
HUD = ROOT + r"\games\duckov\scripts\hud.gd"
TSCN = ROOT + r"\games\duckov\scenes\hud.tscn"
AUDIT = ROOT + r"\games\duckov\tools\ui_layout_audit.gd"


def rd(p):
    with io.open(p, "r", encoding="utf-8", newline="") as f:
        return f.read()


def wr(p, s):
    with io.open(p, "w", encoding="utf-8", newline="") as f:
        f.write(s)


def sub_once(text, old, new, tag):
    # 幂等：改完的结果已经在原文里就跳过，方便重复跑
    if new in text:
        return text
    if text.count(old) != 1:
        print("FAIL %s: anchor x%d" % (tag, text.count(old)))
        sys.exit(1)
    return text.replace(old, new)


# ---------------------------------------------------------------- 1. hud.gd
s = rd(HUD)

const_block = (
    "## S5 武器信息槽的可用宽度：契约给 320，Label 锚点宽 296，再留一点内边距。\n"
    "const INFO_MAX_W := 292.0\n"
)
if "const INFO_MAX_W" not in s:
    s = sub_once(s, "@onready var _info: Label = $Info\n",
                 const_block + "@onready var _info: Label = $Info\n", "const")
# 幂等兜底：万一插重了，把后面那一块删掉
while s.count(const_block.split("\n")[0]) > 1:
    j = s.rfind(const_block.split("\n")[0])
    end = s.find("const INFO_MAX_W := 292.0\n", j)
    if end < 0:
        break
    s = s[:j] + s[end + len("const INFO_MAX_W := 292.0\n"):]
s = sub_once(
    s,
    "func _ready() -> void:\n\tDuckovSkin.apply(self)\n\t_register_hints()\n",
    "func _ready() -> void:\n\tDuckovSkin.apply(self)\n\t_register_hints()\n\t_info_setup()\n",
    "ready")

new_labels = u'''## 武器信息（S5）：两行紧凑排版 + 逐字截断。
##
## S5 的宽度是硬契约（§5）：右下角最多 320 px，越过去就压到左边的 S4 提示带上。
## Label 的最小宽度由内容决定，锚点给的 296 拦不住超长文本 —— 之前一行
## "枪名 [类型] 模式 弹药名 30/150" 在 22 号字下把 Label 撑到 517 px，直接骑在
## 提示带头上。所以这里按真实字宽预先砍字，宁可少几个字也不许撑宽槽位。
var _info_src := ""


func _update_labels() -> void:
	if _weapon == null:
		return
	var l1 := "%s  %s  %s" % [
		_weapon.get_weapon_type_name(), _weapon.get_fire_mode_name(),
		_weapon.get_ammo_name()]
	var l2 := "%s   %d / %d" % [
		_weapon.get_weapon_name(), _weapon.get_ammo(), _weapon.get_reserve()]
	if _weapon.is_reloading():
		l2 = "%s   换弹中 %d%%" % [_weapon.get_weapon_name(),
			int(_weapon.reload_progress() * 100.0)]
	var src := l1 + "\\n" + l2
	if src == _info_src:
		return
	_info_src = src
	_info.text = "%s\\n%s" % [_fit_line(l1), _fit_line(l2)]


## 单行按真实字宽逐字截断，装不下就砍尾巴加省略号。只在文本变化时跑，
## 免得每帧做一串字体量宽。
func _fit_line(s: String) -> String:
	var fs := maxi(int(_info.get_theme_font_size("font_size")), 8)
	if HintBroker.measure(s, fs) <= INFO_MAX_W:
		return s
	var out := s
	while out.length() > 1 and HintBroker.measure(out + "…", fs) > INFO_MAX_W:
		out = out.substr(0, out.length() - 1)
	return out + "…"


## S5 槽的布局约束：关掉自动换行、超出按省略号裁（第二层保险），
## 锚点宽度由 tscn 给，最小宽度不让内容顶开。
func _info_setup() -> void:
	_info.autowrap_mode = TextServer.AUTOWRAP_OFF
	_info.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_info.custom_minimum_size = Vector2(0.0, 0.0)


'''
pat = re.compile(r"func _update_labels\(\) -> void:\n.*?\n\nfunc _draw\(\) -> void:", re.S)
mark = "## 武器信息（S5）"
if "_fit_line" in s:
    # 已经改过了：正则把尾巴上新加的 _fit_line 也算进匹配区间，重复插了一次块，
    # 这里把多出来的那一块删掉。
    while s.count('var _info_src := ""') > 1:
        i1 = s.find(mark)
        i2 = s.find(mark, i1 + 1)
        if i2 < 0:
            break
        s = s[:i1] + s[i2:]
    if s.count('var _info_src := ""') != 1:
        print("FAIL 去重失败 %d" % s.count('var _info_src := ""'))
        sys.exit(1)
else:
    if len(pat.findall(s)) != 1:
        print("FAIL update_labels anchor x%d" % len(pat.findall(s)))
        sys.exit(1)
    s = pat.sub(lambda m: new_labels.rstrip("\n") + "\n\nfunc _draw() -> void:", s, count=1)
wr(HUD, s)
print("ok hud.gd")

# ---------------------------------------------------------------- 2. hud.tscn
t = rd(TSCN)
t = sub_once(t, "theme_override_font_sizes/font_size = 22",
             "theme_override_font_sizes/font_size = 16", "tscn-font")
t = sub_once(t, "offset_top = -62.0", "offset_top = -72.0", "tscn-top")
wr(TSCN, t)
print("ok hud.tscn")

# ---------------------------------------------------------------- 3. audit
a = rd(AUDIT)
a = sub_once(
    a,
    "\t_bottom = Rect2i(0, maxi(_size.y - 200, 0), _size.x, mini(200, _size.y))",
    "\t_apply_res_args()\n\t_bottom = Rect2i(0, maxi(_size.y - 200, 0), _size.x, mini(200, _size.y))",
    "audit-call")

res_fn = u'''## 命令行可以强制 UI 基准尺寸：godot ... -- --ui 1024x768
##
## 游戏画在 SubViewport 里，真正决定 UI 布局的是 SubViewport 的大小；
## --resolution 只改窗口，stretch/canvas_items 下根视口还是基准尺寸。
## 自定义参数只在 `--` 之后，Godot 4 里得读 get_cmdline_user_args()。
func _apply_res_args() -> void:
	var args: Array[String] = []
	for a in OS.get_cmdline_args():
		args.append(String(a))
	for a in OS.get_cmdline_user_args():
		args.append(String(a))
	for i in args.size():
		var a := args[i]
		var val := ""
		if a.begins_with("--ui="):
			val = a.substr(5)
		elif a == "--ui" and i + 1 < args.size():
			val = args[i + 1]
		else:
			continue
		var p := val.split("x")
		if p.size() != 2:
			continue
		if not String(p[0]).is_valid_int() or not String(p[1]).is_valid_int():
			continue
		_size = Vector2i(int(p[0]), int(p[1]))
		print("[audit] 强制 UI 尺寸 %d x %d" % [_size.x, _size.y])
		return


'''
a = sub_once(a, "# ---------------------------------------------------------------- 1 主界面",
             res_fn + "# ---------------------------------------------------------------- 1 主界面",
             "audit-fn")
wr(AUDIT, a)
print("ok ui_layout_audit.gd")

# ---------------------------------------------------------------- 4. vehicle_ui.gd
# 未上车时的载具预览面板（S5）整体再上移 18px：它和 HUD 的武器信息同占右下角，
# 原来底边压到 574，跟 Info 顶边 571 撞了 3px。上移到和驾驶面板同一顶边 480，
# 底边 556，给 Info 留 15px。
v = ROOT + r"\games\duckov\scripts\vehicle\vehicle_ui.gd"
c = rd(v)
for old, new in (("size.y - 150.0", "size.y - 168.0"),
                 ("size.y - 138.0", "size.y - 156.0"),
                 ("size.y - 114.0", "size.y - 132.0")):
    c = c.replace(old, new)
wr(v, c)
print("ok vehicle_ui.gd")

# ---------------------------------------------------------------- 5. register 去重键
# 同一个 owner 会在同一 ctx 下注册两档（CONTEXT 键位组 + TUTORIAL 长帮助）。
# 原来按 owner+ctx 覆盖，第二条把第一条顶掉了 —— 提示带上跑出来的是长帮助，
# 这既是"提示挤在一起"的观感来源，也让 H 键的长帮助形同虚设。
b = ROOT + r"\games\duckov\scripts\ui\hint_broker.gd"
d = rd(b)
d = sub_once(
    d,
    '\t\tif StringName(_reqs[i]["owner"]) == owner and StringName(_reqs[i]["ctx"]) == ctx:',
    '\t\tif (StringName(_reqs[i]["owner"]) == owner and StringName(_reqs[i]["ctx"]) == ctx\n'
    '\t\t\t\tand int(_reqs[i]["prio"]) == prio):',
    "register")
wr(b, d)
print("ok hint_broker.gd")

# ---------------------------------------------------------------- 6. S6 提示限宽
s = rd(HUD)
if "PROMPT_FONT_SIZE" not in s:
    s = sub_once(s, "const INFO_MAX_W := 292.0\n",
                 "const INFO_MAX_W := 292.0\n## S6 交互提示的字号\nconst PROMPT_FONT_SIZE := 20\n",
                 "prompt-const")

pat2 = re.compile(u"## 单行按真实字宽.*?return out \+ \"…\"", re.S)
if len(pat2.findall(s)) != 1 and "_fit_text(" not in s:
    print("FAIL fit_line anchor x%d" % len(pat2.findall(s)))
    sys.exit(1)
if "_fit_text(" not in s:
    s = pat2.sub(lambda m: u'''## 按真实字宽逐字截断：装不下就砍尾巴加省略号。
func _fit_text(s: String, max_w: float, fs: int) -> String:
	if HintBroker.measure(s, fs) <= max_w:
		return s
	var out := s
	while out.length() > 1 and HintBroker.measure(out + "…", fs) > max_w:
		out = out.substr(0, out.length() - 1)
	return out + "…"


## S5 那两行的截断入口：字号跟 Label 的 theme override 保持一致。
func _fit_line(s: String) -> String:
	return _fit_text(s, INFO_MAX_W,
		maxi(int(_info.get_theme_font_size("font_size")), 8))''', s, count=1)

pat3 = re.compile(r"func _draw_prompt\(\) -> void:\n.*?\nfunc _spread_radius_px\(\) -> float:", re.S)
if len(pat3.findall(s)) != 1 and "PROMPT_FONT_SIZE) " not in s:
    print("FAIL draw_prompt anchor x%d" % len(pat3.findall(s)))
    sys.exit(1)
if len(pat3.findall(s)) >= 1:
    s = pat3.sub(lambda m: u'''func _draw_prompt() -> void:
	var text := HintBroker.interact()
	if text == "":
		HintBroker.clear_note(&"hud.prompt")
		return
	var font := DuckovSkin.THEME.default_font
	# 居中提示不是"屏幕居中"，而是"S3 与 S5 之间那条走廊居中"：窄屏时屏幕中心
	# 正好压在右侧载具面板上（1024 宽实测压进去 26 px）。走廊不够宽就按真实字宽
	# 截断，绝不许越出左右两个槽位。
	var x0 := HintBroker.S3_W + HintBroker.BAND_GAP
	var x1 := size.x - HintBroker.S5_W - HintBroker.BAND_GAP
	var room := maxf(x1 - x0 - 28.0, 80.0)
	var s := _fit_text(text, room, PROMPT_FONT_SIZE)
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, PROMPT_FONT_SIZE).x
	var cx := (x0 + x1) * 0.5
	var y := size.y - 100.0
	var box := Rect2(cx - w * 0.5 - 14.0, y - 24.0, w + 28.0, 36.0)
	_skin_box(&"panel", box)
	HintBroker.note(&"hud.prompt", box)
	draw_string(font, Vector2(cx - w * 0.5, y), s,
		HORIZONTAL_ALIGNMENT_LEFT, -1, PROMPT_FONT_SIZE, DuckovSkin.color(&"text_hover"))


func _spread_radius_px() -> float:''', s, count=1)
wr(HUD, s)
print("ok hud.gd(2)")

# ---------------------------------------------------------------- 7. 载具预览再上移
c = rd(v)
for old, new in (("_draw_box(px, size.y - 168.0, 76.0)", "_draw_box(px, size.y - 208.0, 76.0)"),
                 ("Rect2(px, size.y - 168.0, PANEL_W, 76.0)", "Rect2(px, size.y - 208.0, PANEL_W, 76.0)"),
                 ("size.y - 156.0, near.def_name()", "size.y - 196.0, near.def_name()"),
                 ('size.y - 132.0, "油量"', 'size.y - 172.0, "油量"')):
    c = c.replace(old, new)
wr(v, c)
print("ok vehicle_ui.gd(2)")

# ---------------------------------------------------------------- 8. 精简档也要带 MORE
# S6 有内容时提示带降成 3 个 token，被挤掉的那些只剩 H 键能看，所以精简档
# 必须把 "H 更多操作" 一起拼上，不然玩家根本不知道还有长帮助。
d = rd(b)
d = sub_once(
    d,
    "\t\tfor i in mini(tokens.size(), COMPACT_TOKENS):\n\t\t\tcompact.append(tokens[i])\n\t\ttokens = compact",
    "\t\tfor i in mini(tokens.size(), COMPACT_TOKENS):\n\t\t\tcompact.append(tokens[i])\n"
    "\t\tcompact.append(MORE)\n\t\ttokens = compact",
    "more")
wr(b, d)
print("ok hint_broker.gd(2)")

# ---------------------------------------------------------------- 9. 面板里不再精简
# 精简档是为了给 S6 让位，但全屏面板（背包 / 改枪 / 据点）打开时 S6 根本不画，
# 这时候再把键位砍成 3 个纯属白白丢信息。
d = rd(b)
d = sub_once(
    d,
    "\tif best_prio == Prio.CONTEXT and interact() != \"\" and tokens.size() > COMPACT_TOKENS:",
    "\tif (best_prio == Prio.CONTEXT and interact() != \"\"\n"
    "\t\t\tand tokens.size() > COMPACT_TOKENS and not UiGuard.mouse_taken()):",
    "compact")
wr(b, d)
print("ok hint_broker.gd(3)")
