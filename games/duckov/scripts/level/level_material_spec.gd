extends Resource
const SCRIPT_PATH := "res://games/duckov/scripts/level/level_material_spec.gd"
## MAP.0 / M-13 —— 关卡材质库规范（资源化）。
##
## 事实源是 Unity 原文件：MeshRenderer -> Material -> Texture2D 这条链只在
## Unity 资产里存在，AssetStudio 导出的 obj 不带 mtl，进 Godot 后全部是无贴图
## 的裸网格。tools/_unity_mat_dump.py 把链抽成
## data/unity_<id>_materials.json，tools/_level_mat_build.py 再把它翻成
## art/level/materials/<id>_materials.tres（LevelMaterialLib）。
##
## 字段对照（_unity_mat_dump.py 的键 -> Godot StandardMaterial3D）：
##   mat / mat_pid         -> （只做去重签名，不进产物）
##   color  (_Color)       -> albedo_color
##   smooth (_Glossiness)  -> roughness = 1 - smooth（下限 0.02）
##   metallic(_Metallic)   -> metallic
##   bump_scale(_BumpScale)-> normal_scale
##   uv_scale(_MainTex.m_Scale) -> uv1_scale
##   tex.albedo (_MainTex/_BaseMap)     -> albedo_texture
##   tex.normal (_BumpMap/_NormalMap)   -> normal_texture + normal_enabled
##   tex.emission(_EmissionMap)         -> emission_texture + emission_enabled
##   slots                 -> （记录命中了哪个槽位，便于回溯）
##
## 两张图共用一张贴图时，法线判定跟着**贴图名**走（<X>_N / <X>_Normal），
## 不跟着"这次是哪个槽位引用它"走，否则 --level 的顺序会翻转 .import
## 并触发引擎重导。已经在盘上的 .import 一律沿用（引擎写进去的 uid /
## normal_map / invert_y 是那张贴图的事实）。
##
## 新图想改阈值就改这份资源，不改代码。

# ---------- 产物与命名 ----------
## 材质库产物目录（相对 games/duckov/art/level/materials）
@export var lib_dir := "res://games/duckov/art/level/materials"
## 产物命名：%s = 关卡 id
@export var lib_name_fmt := "%s_materials.tres"
## 贴图产物目录
@export var tex_dir := "res://games/duckov/art/level/textures"
## 导出网格目录（审计拿它当"这张图真能落到渲染里的网格"的界）
@export var mesh_dir := "res://games/duckov/art/level/meshes"
## Unity 材质 dump：%s = 关卡 id。没有这份就说明这张图没有 Unity 材质源
## （合成图 m0synth、拼图世界 world 都走这条）
@export var unity_json_fmt := "res://games/duckov/data/unity_%s_materials.json"

# ---------- 审计阈值 ----------
## 宣告已烘焙（LevelConfig.baked）的图必须能读到材质库，否则算红
@export var require_lib_when_baked := true
## 本图实际用到的网格里，能解析出材质的比例下限（低于 = 红）
@export var min_coverage := 0.60
## 低于这个覆盖率只是提醒（黄）：多半是道具级小物件没进 Unity 材质 dump
@export var warn_coverage := 0.85
## 材质库至少要有这么多条才说明转换脚本真的跑了
@export var min_lib_keys := 32
## 单图最多报这么多条"没材质"提示，其余只报条数
@export var note_limit := 12
## 库里挂上 albedo_texture 的材质占比下限（低于 = 黄；一个都没有 = 红）。
## 纯色材质是合法的，所以只做提醒，不直接判死
@export var min_textured := 0.90
## albedo 槽上挂了"名字像法线"的贴图，允许条数（> 0 就是转换串了槽）
@export var max_normal_misassign := 0
## 贴图的 .import 里 compress/normal_map 与贴图名判定不一致，允许条数。
## 法线贴图被当 sRGB 导进来（=0）颜色会发灰、光照全错
@export var max_import_mismatch := 0

# ---------- ΔE（M-13 的"主要材质色差"判据） ----------
## 主要材质（按 Unity 侧 uses 排序取前 N 个去重材质）的色差上限（CIE76 ΔE）。
## 口径与 M-16 截图对拍一致：两侧都先按 sRGB 还原成"表面最终色"
## （贴图均值 × 材质色，乘法在线性空间做），再算 Lab 距离。
## 待做清单 M-13 验收写的是「主要材质 ΔE ≤ 5」，这里就是那条。
@export var max_delta_e := 5.0
## 取多少个"主要材质"算 ΔE。全量（1100 个网格 / 300 张贴图）太慢，
## 量产 CI 只盯用量最高的这一批；想全量用 `--de-full`。
@export var delta_e_top := 12
## 算贴图均值时把图缩到 N×N。缩到 16×16 已经足够稳（实测与 64×64 差 < 0.01 ΔE）
@export var delta_e_tex_side := 16
## Unity 说有 albedo 贴图、Godot 材质上挂的却是另一张（或干脆没挂），允许条数。
## 名字按 `_unity_mat_dump.py` 的 `<name> @<pid>.png` 还原，转换脚本抄的是同一条规则
@export var max_delta_e_tex_gap := 0
## Unity 说有的 albedo 贴图在盘上找不到（没导出来 = 材质不可能还原），允许条数
@export var max_delta_e_tex_missing := 0


func lib_path(level_id: String) -> String:
	return "%s/%s" % [lib_dir, lib_name_fmt % level_id]


## 法线贴图判定：<X>_N / <X>_Normal，带可选的尾部编号。
## 只看**贴图名**，不看这次是哪个槽位引用它 —— 一张贴图被两张图分别当
## albedo 和 normal 引用时，名字才是唯一稳定的事实。
## 规则从 tools/_level_mat_build.py 抄过来，两边必须一致。
func looks_like_normal(tex_path: String) -> bool:
	var stem: String = tex_path.get_file().get_basename()
	stem = stem.split(" @")[0]
	var re := RegEx.create_from_string("(?i)(_nm|_nrm|_n|normal)(?:[ _]?\\d+)?$")
	return re.search(stem) != null


static func defaults() -> Resource:
	var s: Resource = (load(SCRIPT_PATH) as Script).new()
	s.resource_name = "default_material_spec"
	return s
