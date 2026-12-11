extends SceneTree
## MAP.0 / M-02 —— 合成验证图夹具（m0synth）。
##
## "换 id 即可跑通另一张图"这句话需要一个能反复重跑的证明：真实源图只有
## level10 / level34 两张，且它们的产物是别人的地盘不能乱动。所以这里生成
## 一张**完全合成**的小图，专门用来证明量产链路与具体关卡无关：
##
##   * 几何全部是 BoxMesh，坐标、命名都是人写的，不依赖任何导出物；
##   * 命名覆盖 M-03 六类判据：exclude / door / window / structure /
##     vegetation / prop（含大件兜底与小件不参与碰撞两条）；
##   * 有一扇真门贴在整面墙上，靠 M-08 开凿规范打洞（不是预先留豁口）；
##   * 有楼梯 + 二层平台 + 屋顶，给 M-09 可达性 BFS 出题；
##   * 有 Terrain_* 地面与 Road_* 路面，让 M-06 地形与 M-07 掩码有东西可烘；
##   * M-10：三扇门（钥匙门 / 门禁卡门 / 一扇上锁但没登记的，故意留成欠债）
##     + 一段炸药墙，命名命中提取规则，钥匙物品与耐久由人工标记表
##     m0synth_markers_manual.json 补齐。
##
## 用法：
##   godot --headless --path . --script res://games/duckov/tools/map0_make_synth.gd
## 换 id / 换尺寸（M-01/M-02 的参数化自证：同一份生成器出任意图）：
##   ... --script res://games/duckov/tools/map0_make_synth.gd -- --id m0synth2 --size 80
## 注入缺陷（证明门禁会判红，而不是永远绿；给 map0_gate_probe.py 用）：
##   ... -- --id m0bad --defect float,oob,roadflood,badmark
##   float      2 m 箱子吊在 20 m 高          → level_audit 悬空
##   oob        箱子抬到 y=1200（垂直上限 400） → map0_consistency 红
##   roadflood  路面占掉 88% 图面（上限 0.35） → terrain_mask_audit 红
##   badmark    钥匙门人工标记不写钥匙 id      → level_markers 红
##   dupface    同网格同位姿重复实例           → level_audit 重叠面红
##   airwall / doorblock / pit / chunkmiss 不是源场景能表达的：空气墙是"碰撞层比
##   渲染层多一块"（源场景加盒子渲染层一定也加）、堵门要在碰撞产物里加碰撞体、
##   洼地会被 bake_terrain 的 _fill_pits 自动垫平、块丢失是产物文件没了。这四条
##   改由 map0_inject.gd 在烘焙产物上注入，见该脚本头部。
##
## 缺陷的"体型"必须选对，否则门禁根本看不见它（这条本身就是实测结论）：
##   * footprint = 最长边；< 3 m 判 prop_small，不参与碰撞，悬空/尺度门禁都不看它；
##   * 深探 float_deep_probe=30 m，底面下方 30 m 内有支撑只算"远支撑"，不算悬空；
##   * 悬空检查跳过 footprint > 60 m 的件（大地形/整栋外壳当地基）。
## 所以 float 用 4 m 箱吊到底面 31 m（刚好躲开 30 m 深探），oob 用 62 m 长杆抬到
## y=1200（>60 m 免查悬空、投影只占 0.9% 图面，不污染掩码门禁）。
## float 那张图要在 --size 96 下跑：底面必须 >30 m，加上箱高就顶到 35 m，而
## Y-up 判据要求 水平 ≥ 竖直×2，64 m 的图（上限 32 m）会被同一处坏点连带打红，
## 96 m 的图（上限 48 m）才能把"悬空"和"尺度"两条门禁干净分开。
##
## 生成物：
##   res://games/duckov/art/level/unity_m0synth.tscn
##   res://games/duckov/data/levels/m0synth.tres
## 之后按规范跑 level_bake / bake_terrain / level_audit / terrain_pit_audit /
## map0_consistency / terrain_mask_audit 六步即可。

const LevelRegistry := preload("res://games/duckov/scripts/level/level_registry.gd")

var ID := "m0synth"
var SCENE_PATH := "res://games/duckov/art/level/unity_m0synth.tscn"
## 局部坐标范围：[-size/2, size/2]²，出生点在南边空地（默认 64 → [-32,32]²、spawn z=24）
var WORLD_RECT := Rect2(-32.0, -32.0, 64.0, 64.0)
var MAP_SIZE := Vector2(64.0, 64.0)
var SPAWN := Vector3(0.0, 0.05, 24.0)
## 几何整体缩放（默认 64 时为 1.0；--size 80 时 1.25），保证内容始终落在世界矩形内
var SCALE := 1.0
## --defect 注入的缺陷清单（空 = 干净图）
var DEFECTS: Array[String] = []


func _initialize() -> void:
	# 参数化：--id / --size；不给参数时与旧行为逐字节一致
	ID = _arg("--id", ID)
	var size := float(_arg("--size", "64.0"))
	SCALE = size / 64.0
	SCENE_PATH = _arg("--scene", "res://games/duckov/art/level/unity_%s.tscn" % ID)
	MAP_SIZE = Vector2(size, size)
	WORLD_RECT = Rect2(-size * 0.5, -size * 0.5, size, size)
	SPAWN = Vector3(0.0, 0.05, size * 0.375)
	for p in _arg("--defect", "").split(","):
		var d := (p as String).strip_edges()
		if not d.is_empty():
			DEFECTS.append(d)
	var t0 := Time.get_ticks_msec()
	var e := _write_scene()
	if not e.is_empty():
		print("[map0-synth] FAIL 场景：%s" % e)
		quit(2)
		return
	e = _write_manual()
	if not e.is_empty():
		print("[map0-synth] FAIL 人工标记：%s" % e)
		quit(2)
		return
	e = _write_config()
	if not e.is_empty():
		print("[map0-synth] FAIL 配置：%s" % e)
		quit(2)
		return
	print("[map0-synth] ok 场景=%s 配置=%s 用时=%dms" % [
		SCENE_PATH, LevelRegistry.config_path(ID), Time.get_ticks_msec() - t0])
	print(LevelRegistry.table())
	quit(0)


# ---------- 源场景 ----------

func _write_scene() -> String:
	var root := Node3D.new()
	root.name = "unity_%s" % ID
	_build(root)
	var ps := PackedScene.new()
	if ps.pack(root) != OK:
		return "pack 失败"
	var err := ResourceSaver.save(ps, SCENE_PATH)
	root.free()
	if err != OK:
		return "写盘失败(err=%d)：%s" % [err, SCENE_PATH]
	return ""


## 布局（局部坐标，Y-up，米）：
##   地面   64×64 的薄面，顶面 y=0（真实地形网格也是薄面，厚度会让高度场偏低）
##   路面   南北向 6 m 宽，x=-16
##   房屋   x∈[4,20] z∈[-8,8]，四整面墙 + 一扇贴上去的门 + 两扇窗 + 屋顶
##          室内地坪比地面高 0.35 m，逼出 bake_terrain 的建筑裙边（M-07 夯实土）
##   楼梯   5 级，每级 0.6 m，从 z=-8 往 +z 爬到 3.0 m 露台
##   露台   实体块（底面落地，顶面 3.3 m）
##   二层   露台上四根柱子撑起的平台（底面 6.3 m）
func _build(root: Node3D) -> void:
	# 1) 地面 / 路面（structure；名字命中 ground / road，M-06 与 M-07 靠它）
	_box(root, "Terrain_Ground_Synth", Vector3(64.0, 0.04, 64.0), Vector3(0.0, -0.02, 0.0))
	_box(root, "Road_Main", Vector3(6.0, 0.04, 64.0), Vector3(-16.0, 0.0, 0.0))

	# 2) 房屋：四面整墙，门是"贴上去"的，洞由 M-08 开凿规范打出来
	_box(root, "Wall_N", Vector3(16.3, 4.0, 0.3), Vector3(12.0, 2.0, -8.0))
	_box(root, "Wall_S", Vector3(16.3, 4.0, 0.3), Vector3(12.0, 2.0, 8.0))
	_box(root, "Wall_E", Vector3(0.3, 4.0, 16.3), Vector3(20.0, 2.0, 0.0))
	_box(root, "Wall_W", Vector3(0.3, 4.0, 16.3), Vector3(4.0, 2.0, 0.0))
	_box(root, "Floor_House", Vector3(16.0, 0.35, 16.0), Vector3(12.0, 0.175, 0.0))
	_box(root, "Door_Front", Vector3(2.0, 2.2, 0.16), Vector3(11.0, 1.45, 8.0))
	_box(root, "Window_Glass_01", Vector3(1.6, 1.4, 0.16), Vector3(7.0, 2.4, 8.0))
	_box(root, "Window_Glass_02", Vector3(1.6, 1.4, 0.16), Vector3(15.5, 2.4, 8.0))
	_box(root, "Roof_Main", Vector3(17.0, 0.3, 17.0), Vector3(12.0, 4.15, 0.0))

	# 3) 楼梯 + 露台 + 二层平台（M-09 可达性）
	for i in 5:
		var h := 0.6 * float(i + 1)
		_box(root, "Stair_0%d" % (i + 1), Vector3(3.0, h, 1.2),
			Vector3(-24.0, h * 0.5, -7.4 + 1.2 * float(i)))
	_box(root, "Plat_Terrace", Vector3(8.0, 3.3, 6.0), Vector3(-24.0, 1.65, 1.0))
	for i in 4:
		var sx := -27.0 + float(i % 2) * 6.0
		var sz := -1.0 + float(i / 2) * 4.0
		_box(root, "Wall_Pillar_0%d" % (i + 1), Vector3(0.8, 2.7, 0.8),
			Vector3(sx, 4.65, sz))
	_box(root, "Plat_2F", Vector3(8.0, 0.4, 6.0), Vector3(-24.0, 6.5, 1.0))

	# 4) 植被：大树够大保留碰撞，小灌木不挡路
	_box(root, "Tree_Oak", Vector3(1.0, 6.0, 1.0), Vector3(-22.0, 3.0, -22.0))
	_box(root, "Bush_Small", Vector3(0.9, 0.9, 0.9), Vector3(-20.0, 0.45, -19.0))

	# 5) 道具：小件不参与碰撞，大件（集装箱 / 围栏）参与
	_box(root, "Prop_Crate", Vector3(0.6, 0.6, 0.6), Vector3(-6.0, 0.3, 14.0))
	_box(root, "Prop_Container", Vector3(6.0, 2.5, 2.5), Vector3(-14.0, 1.25, 22.0))
	_box(root, "Fence_Line", Vector3(14.0, 1.2, 0.2), Vector3(0.0, 0.6, -26.0))

	# 6) M-10：三扇门（一扇普通、两扇上锁并已登记钥匙 / 凭证）+ 一扇上锁但没登记
	#    （故意留成欠债，好让审计的 debt 分支有确定输入）+ 一段炸药墙
	_box(root, "Door_Key_Vault", Vector3(2.0, 2.4, 0.2), Vector3(26.0, 1.2, 0.0))
	_box(root, "Door_Card_Lab", Vector3(2.0, 2.4, 0.2), Vector3(26.0, 1.2, 6.0))
	_box(root, "Door_Vault_Steel", Vector3(2.0, 2.4, 0.2), Vector3(26.0, 1.2, -6.0))
	_box(root, "Wall_Destructible_Weak", Vector3(5.0, 3.0, 0.4), Vector3(-8.0, 1.5, -12.0))

	# 7) 隐形代理：碰都不能碰（混进碰撞层就是空气墙）
	_box(root, "Col_Proxy", Vector3(3.0, 3.0, 3.0), Vector3(24.0, 1.5, 24.0))
	_box(root, "Trigger_Zone", Vector3(2.0, 2.0, 2.0), Vector3(-26.0, 1.0, 22.0))

	_defects(root)
	_own(root, root)


## 缺陷注入：每个开关只针对一条门禁的判据，方便定位「哪条门禁没长牙」
func _defects(root: Node3D) -> void:
	if DEFECTS.has("float"):
		# 悬空：4 m 箱（footprint ≥ 3 才有碰撞），**底面固定在 31 m**——再往下
		# 深探 30 m 也探不到地面（地面顶在 0 m 附近），判"真悬空"而不是"远支撑"。
		# 这里的 y 不跟着 SCALE 走，否则换尺寸悬空高度就跟着变，测的就不是同一件事
		_box(root, "Crate_Float_Debug", Vector3(4.0, 4.0, 4.0),
			Vector3(-28.0, (31.0 + 2.0 * SCALE) / SCALE, 28.0))
	if DEFECTS.has("oob"):
		# 出界：62 m 长杆抬到 y=1200，把整图包围盒顶到 1200 m（上限 400）。
		# footprint 62 > 60，level_audit 不拿它当地基去查悬空，红只落在尺度门禁上；
		# 杆很细，投影只占 0.9% 图面，不会顺手把掩码门禁也带红
		_box(root, "Sky_Junk_Debug", Vector3(62.0, 0.6, 0.6), Vector3(10.0, 1200.0, 10.0))
	if DEFECTS.has("roadflood"):
		# 路面占比 60²/64² ≈ 0.88，阈值上限 0.35
		_box(root, "Road_Flood_Debug", Vector3(60.0, 0.04, 60.0), Vector3(0.0, 0.03, 0.0))
	if DEFECTS.has("dupface"):
		# 重叠面：两个**同名字**的墙体实例、位姿与尺寸一模一样。_check_overlap 的
		# key 是 name|量化AABB（overlap_eps=0.002），而 Godot 只保证同一父节点下
		# 名字唯一，所以两份必须挂在不同父节点下，否则第二个会被自动改名成
		# Wall_Dup_Debug_2，key 就散了、门禁看不见。overlap_max=0，一条就红。
		var a := Node3D.new()
		a.name = "DupA"
		var b := Node3D.new()
		b.name = "DupB"
		root.add_child(a)
		root.add_child(b)
		for p in [a, b]:
			_box(p as Node, "Wall_Dup_Debug", Vector3(4.0, 3.0, 4.0),
				Vector3(24.0, 1.5, -22.0))


func _box(parent: Node, nm: String, size: Vector3, center: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	var bm := BoxMesh.new()
	bm.size = size * SCALE
	mi.mesh = bm
	mi.transform = Transform3D(Basis.IDENTITY, center * SCALE)
	parent.add_child(mi)
	return mi


## pack 之前把 owner 指到根，否则保存出来的场景是空的
func _own(n: Node, root: Node) -> void:
	for c in n.get_children():
		c.owner = root
		if c.get_child_count() > 0:
			_own(c, root)


## M-10 人工标记：命名只能认出"这是扇门"，认不出要哪把钥匙。真实图里这张表
## 由关卡设计填，合成图里写死，好让 markers 提取 / 审计有确定的期望值。
func _write_manual() -> String:
	var entries: Array[Dictionary] = [
		{
			"source_name": "Door_Key_Vault",
			"type": "door_key",
			"require_item_id": "key_apartment101",
			"notes": "合成图：钥匙门（原作 Door + InteractableBase.requireItemId=1086）",
		},
		{
			"source_name": "Door_Card_Lab",
			"type": "door_credential",
			"require_item_id": "key_card_blue",
			"credential_level": "1",
			"notes": "合成图：凭证门（原作 MasterKeysManager 那条分支）",
		},
		{
			"source_name": "Wall_Destructible_Weak",
			"type": "destructible",
			"hp": 120,
			"breach_tool": "explosive",
			"breach_radius": 3.5,
			"save_key": "Breakable_%s_wall_weak" % ID,
			"notes": "合成图：炸药墙（原作 Breakable + createExplosion）",
		},
	]
	if DEFECTS.has("badmark"):
		# 缺陷注入：钥匙门登记了却不写钥匙 id，markers 门禁必须判红
		entries.append({
			"source_name": "Door_Vault_Steel",
			"type": "door_key",
			"notes": "缺陷注入：故意不给 require_item_id",
		})
	var txt := JSON.stringify({"entries": entries}, "\t")
	var p := "res://games/duckov/data/levels/%s_markers_manual.json" % ID
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		return "写不了：%s" % p
	f.store_string(txt)
	f.close()
	return ""


# ---------- 配置 ----------

func _write_config() -> String:
	var cfg := LevelRegistry.single(ID, SCENE_PATH, "MAP.0 合成验证图")
	cfg.display_name = "MAP.0 合成验证图 %s" % ID
	cfg.main_map = ID
	cfg.map_size = MAP_SIZE
	cfg.world_rect = WORLD_RECT
	cfg.spawn = SPAWN
	cfg.baked = false
	cfg.notes = ("MAP.0 M-02 合成验证图：几何由 map0_make_synth.gd 生成，用来证明"
		+ "量产链路与具体关卡无关；覆盖 M-03 六类判据、M-08 门洞开凿、M-09 楼梯/二层、"
		+ "M-10 钥匙/凭证门与炸药墙标记。")
	return LevelRegistry.save(cfg)


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if (args[i] as String) == flag and i + 1 < args.size():
			return args[i + 1] as String
	return fallback
