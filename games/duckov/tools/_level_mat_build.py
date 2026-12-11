"""Build the level material library for warducks.

Input : data/unity_level<N>_materials.json (from _unity_mat_dump.py), one per
        stitched tile — they are merged, so a mesh only needs to resolve in one
        of them
        art/level/meshes/*.obj           (baked level meshes)
        GodotAssetPreview/duckov/textures/*.png (AssetStudio texture export)
Output: art/level/textures/*.png + .import
        art/level/materials/<out>_materials.tres
        scripts/level_material_lib.gd
"""
import hashlib
import json
import math
import os
import re
import shutil
import sys

from PIL import Image, ImageStat

PROJ = r"D:\GodotProject\warducks"
GAME_DIR = os.path.join(PROJ, "games", "duckov")
MESH_DIR = os.path.join(GAME_DIR, "art", "level", "meshes")
TEX_DIR = os.path.join(GAME_DIR, "art", "level", "textures")
MAT_DIR = os.path.join(GAME_DIR, "art", "level", "materials")
SRC_TEX = r"D:\GodotProject\GodotAssetPreview\duckov\textures"

USE = ("albedo", "normal", "emission")
BAD = '<>:"/\\|?*'
# 纯白 / 浅白 / 纯黑的占位色在游戏里看成一块白模或黑洞。Unity 侧本来就没画贴图，
# 换一个和沙漠 / 农场地表协调的暖灰。阈值 0.80 由 100 区域白模验收定：
# 0.90 左右的「浅灰」在 light_energy=1.6 下一样会冲成纯白大块。
# 规则同外部预览样稿 build_materials.py，阈值按实拍收紧。
NEUTRAL = (0.55, 0.53, 0.48, 1.0)

# 解包出来的 albedo 大量是浅色图，叠 Unity 的白色 color 和场景 1.6 的太阳光后，
# 整块墙 / 车顶会被冲成纯白无纹理的大白块 —— 材质其实挂上了，视觉上仍是白模。
# data/overbright_textures.json 是全量贴图平均亮度表（由
# D:\\RE\\out\\material_restore\\white_scan_1119\\tex_stats_1119.py 统计），
# 生成脚本与材质审计共用这一份：effective = 贴图亮度 × albedo_color，
# 超过 DIM_TRIGGER 就按 DIM_TARGET 压色。补新贴图后重跑统计即可。
OVERBRIGHT_JSON = os.path.join(GAME_DIR, "data", "overbright_textures.json")
DIM_TARGET = 0.55
DIM_TRIGGER = 0.70

# 注意：不要在这里压 metallic。
# 曾在单模型探针里看到「一半黑一半贴图」的阴阳面，误判为 metallic 过高，
# 加过 METALLIC_CAP=0.25 把 791 条材质从 1.0/0.875 压到 0.25。后来查明那
# 是探针自己的灯光错误：探针用 AMBIENT_SOURCE_COLOR 且没有 sky，背光面拿不到
# 任何环境反射，metallic 面自然纯黑；游戏 wx_environment.tres 是
# ambient_light_source=3(SKY)，有天空 IBL。换成游戏 Environment 后原始
# metallic=1/0.875 的车顶/门框完全正常，压 metallic 反而丢失了金属质感。
# 结论：metallic 保持 Unity 原值，探针必须用游戏 Environment。

# Unity 的法线贴图几乎都叫 <X>_N / <X>_Normal。同一个文件在两张图的 dump 里可能
# 被挂在不同槽位上（一张当 normal、一张当 albedo），只看槽位会让 .import 随
# "--level" 的顺序翻转，进而触发引擎重导。名字是每张贴图固定的，优先用它。
NORMAL_NAME = re.compile(r"(?i)(_nm|_nrm|_n|normal)(?:[ _]?\d+)?$")


def safe(name: str) -> str:
    return "".join("_" if c in BAD else c for c in name).strip().rstrip(".")


def _alpha_of(m: dict) -> float:
    c = m.get("color") or [1.0, 1.0, 1.0, 1.0]
    return c[3] if len(c) > 3 else 1.0


def _is_extreme(m: dict) -> bool:
    c = (m.get("color") or [1, 1, 1, 1])[:3]
    return all(x > 0.80 for x in c) or all(x < 0.05 for x in c)


def _pick(ms: list):
    """选 Unity 材质槽，返回 (材质, 类别)。与外部预览的 pick() 同口径。

    旧实现无条件取 materials[0]：第 0 槽若是 BlackTop / Mat_Transparent 之类
    无贴图的槽，整块墙就落成纯色白模，而贴图其实在后面几个槽里。
    玻璃必须留在第 0 槽 —— 借了别的槽贴图，半透明窗会变成不透明墙砖。
    """
    m0 = ms[0]
    if m0["tex"].get("albedo"):
        return m0, "keep"
    if _alpha_of(m0) < 0.99:
        return m0, "glass"
    for m in ms[1:]:
        if m["tex"].get("albedo"):
            return m, "borrow"      # 整槽替换，不能只换 tex
    return m0, "flat"


def _dim_overbright(m: dict, table: dict) -> bool:
    """贴图亮度 × 底色仍过亮时，按 DIM_TARGET 压 albedo_color，返回是否改动。"""
    t = m["tex"].get("albedo")
    if not t:
        return False
    fname = safe("%s @%d.png" % (t["name"], t["pid"]))
    mean = table.get(fname)
    if mean is None:
        return False
    c = m.get("color") or [1.0, 1.0, 1.0, 1.0]
    eff = float(mean) * min(c[:3])
    if eff <= DIM_TRIGGER:
        return False
    f = DIM_TARGET / eff
    if f >= 1.0:
        return False
    m["color"] = [c[0] * f, c[1] * f, c[2] * f, c[3] if len(c) > 3 else 1.0]
    return True


def _read_import(path: str) -> dict:
    """Pull the values Godot wrote into an existing .import so we can keep them."""
    out = {}
    for line in open(path, encoding="utf-8").read().splitlines():
        if line.startswith("uid="):
            out["uid"] = line
        elif line.startswith("compress/normal_map="):
            out["normal_map"] = line.split("=", 1)[1] == "1"
        elif line.startswith("process/normal_map_invert_y="):
            out["invert_y"] = line.split("=", 1)[1] == "true"
        elif line.startswith("process/fix_alpha_border="):
            out["fix_border"] = line.split("=", 1)[1] == "true"
    return out


def looks_like_normal(fname: str) -> bool:
    stem = os.path.splitext(fname)[0].split(" @")[0]
    return NORMAL_NAME.search(stem) is not None


def copy_texture_safe(src: str, dst: str, is_normal: bool) -> bool:
    """复制贴图；法线若仍是 AssetStudio 的坏通道则自动重建 RGB。

    坏签名 R 恒 ~255、G≈B≈127：Unity RGBA (X,Y,Z,A) 被写成 (A,Y,Y,X)，
    Z 被 Y 覆盖。先用 X=A、Y=G，再按单位法线解 Z=sqrt(1-X^2-Y^2)。
    源目录已从 Unity 原图修好，这里是兜底，防止再次导出坏图时被拷进项目。
    返回 True 表示发生了重建。
    """
    if not is_normal:
        shutil.copyfile(src, dst)
        return False
    im = Image.open(src).convert("RGBA")
    st = [ImageStat.Stat(im.getchannel(i)).mean[0] for i in (0, 1, 2)]
    if not (st[0] > 200 and 110 < st[1] < 150 and 110 < st[2] < 150
            and abs(st[1] - st[2]) < 3):
        shutil.copyfile(src, dst)
        return False
    x = im.getchannel(3)   # 真 X 在 alpha
    y = im.getchannel(1)   # 真 Y 在 green
    px = list(zip(x.getdata(), y.getdata()))
    z = []
    for xv, yv in px:
        xn = (xv - 127.5) / 127.5
        yn = (yv - 127.5) / 127.5
        z.append(int(round(127.5 + 127.5 * math.sqrt(max(0.0, 1 - xn * xn - yn * yn)))))
    out = Image.new("RGB", im.size)
    out.putdata([(xv, yv, zv) for (xv, yv), zv in zip(px, z)])
    out.save(dst)
    return True


def md5_of_res(path: str) -> str:
    return hashlib.md5(path.encode("utf-8")).hexdigest()


def parse_args(argv):
    """--level 34 --level 10 --out world  (--level may repeat)"""
    levels, out = [], None
    rest = list(argv)
    i = 0
    while i < len(rest):
        a = rest[i]
        if a == "--level" and i + 1 < len(rest):
            levels.append(rest[i + 1])
            i += 2
            continue
        if a == "--out" and i + 1 < len(rest):
            out = rest[i + 1]
            i += 2
            continue
        i += 1
    if not levels:
        levels = ["34"]
    if out is None:
        out = "level" + levels[0] if len(levels) == 1 else "world"
    return levels, out


def load_data(levels):
    merged = {}
    for lv in levels:
        p = os.path.join(GAME_DIR, "data", "unity_level%s_materials.json" % lv)
        d = json.load(open(p, encoding="utf-8"))
        for k, v in d.items():
            old = merged.get(k)
            if old is None or v.get("uses", 0) > old.get("uses", 0):
                merged[k] = v
        print("loaded %s: %d meshes" % (os.path.basename(p), len(d)))
    return merged


def main() -> int:
    dry = "--apply" not in sys.argv
    levels, out = parse_args(sys.argv[1:])
    data = load_data(levels)
    objs = sorted(os.path.splitext(f)[0]
                  for f in os.listdir(MESH_DIR) if f.lower().endswith(".obj"))

    # ---- collect the textures we need -------------------------------------
    # AssetStudio dumps the same mesh once per source file, so a few groups
    # only differ in PathID from a mesh we did resolve. Keep a name-only index
    # as a second chance before giving up.
    by_name = {}
    for k, v in data.items():
        if not v["materials"]:
            continue
        nm = k.split(" @")[0]
        prev = by_name.get(nm)
        if prev is None or v["uses"] > prev["uses"]:
            by_name[nm] = v

    need = {}          # "name @pid" -> (label, filename)
    plan = []          # (group, material dict)
    no_data = []
    name_fixed = 0
    neutralized = 0
    dimmed = 0
    overbright = {}
    if os.path.exists(OVERBRIGHT_JSON):
        overbright = json.load(open(OVERBRIGHT_JSON, encoding="utf-8"))
    cats = {}
    for g in objs:
        e = data.get(g)
        if not e or not e["materials"]:
            e = by_name.get(g.split(" @")[0])
            if e:
                name_fixed += 1
        if not e or not e["materials"]:
            no_data.append(g)
            continue
        chosen, cat = _pick(e["materials"])
        # 浅拷贝，只改 color；tex 字典保持只读，避免污染 load_data() 的结果
        m = dict(chosen)
        col = list(m.get("color") or [1.0, 1.0, 1.0, 1.0])
        if len(col) < 4:
            col.append(1.0)
        m["color"] = col
        if not m["tex"].get("albedo") and _is_extreme(m):
            m["color"] = [NEUTRAL[0], NEUTRAL[1], NEUTRAL[2], col[3]]
            neutralized += 1
        if _dim_overbright(m, overbright):
            dimmed += 1
        cats[cat] = cats.get(cat, 0) + 1
        plan.append((g, m))
        for label in USE:
            t = m["tex"].get(label)
            if not t:
                continue
            key = "%s @%d" % (t["name"], t["pid"])
            need[key] = (label, safe("%s @%d.png" % (t["name"], t["pid"])))

    total = 0
    missing_png = []
    for key, (label, fname) in need.items():
        src = os.path.join(SRC_TEX, key + ".png")
        if not os.path.exists(src):
            missing_png.append(key)
            continue
        total += os.path.getsize(src)

    print("level groups (obj)      : %d" % len(objs))
    print("with unity material     : %d" % len(plan))
    print("no unity record         : %d" % len(no_data))
    print("fixed by name fallback  : %d" % name_fixed)
    print("slot choice             : keep=%d borrow=%d glass=%d flat=%d" % (
        cats.get("keep", 0), cats.get("borrow", 0),
        cats.get("glass", 0), cats.get("flat", 0)))
    print("neutral grey fallback   : %d" % neutralized)
    print("overbright dimmed       : %d (table=%d)" % (dimmed, len(overbright)))
    print("textures needed         : %d" % len(need))
    print("png missing on disk     : %d" % len(missing_png))
    print("total png size          : %.2f GB" % (total / 1024 ** 3))
    if dry:
        print("\n(dry run, pass --apply to write)")
        return 0
    # 缺源图时 _write_tres 会拿不到 res_of[key]，宁可整轮不写，别留半张库
    if missing_png:
        print("ERROR: %d source png missing, abort before touching the project" % len(missing_png))
        for k in missing_png[:10]:
            print("  %s" % k)
        return 1

    # ---- copy textures ----------------------------------------------------
    os.makedirs(TEX_DIR, exist_ok=True)
    os.makedirs(MAT_DIR, exist_ok=True)
    res_of = {}
    rebuilt_normals = 0
    for key, (label, fname) in need.items():
        src = os.path.join(SRC_TEX, key + ".png")
        dst = os.path.join(TEX_DIR, fname)
        if copy_texture_safe(src, dst, label == "normal"):
            rebuilt_normals += 1
        res = "res://games/duckov/art/level/textures/" + fname
        res_of[key] = (res, label)
        _write_import(res, fname, label == "normal")
    print("copied %d textures (rebuilt bad normals: %d)" % (len(res_of), rebuilt_normals))

    # ---- dedupe materials -------------------------------------------------
    sig_of, subres = {}, []
    entries = []          # (group, subres_id or None)
    for g, m in plan:
        sig = _sig(m)
        sid = sig_of.get(sig)
        if sid is None:
            sid = "mat_%d" % len(subres)
            sig_of[sig] = sid
            subres.append((sid, m))
        entries.append((g, sid))
    # 纯色 / 玻璃 / 借槽材质都已在 plan 里统一走 _sig 去重，不再另开一条
    # "no_tex" 分支 —— 那条分支会把 Unity 的 normal / emission / metallic 全丢掉，
    # 而且和第 0 槽选错的 bug 是同一个来源。
    out_tres = os.path.join(MAT_DIR, "%s_materials.tres" % out)
    _write_tres(out_tres, subres, entries, res_of)
    _write_lib_gd()
    print("materials (deduplicated): %d" % len(subres))
    print("groups with material    : %d / %d" % (len(entries), len(objs)))
    covered = {g for g, _ in entries}
    for g in objs:
        if g not in covered:
            print("  no material: %s" % g)
    print("wrote %s" % out_tres)
    return 0


def _sig(m):
    t = m["tex"]
    return (t.get("albedo", {}).get("pid"), t.get("normal", {}).get("pid"),
            t.get("emission", {}).get("pid"), tuple(m.get("color") or ()),
            m.get("metallic"), m.get("smooth"), m.get("bump_scale"),
            tuple(m.get("uv_scale") or ()))


def _gvec(v):
    return "Vector2(%s, %s)" % (_num(v[0]), _num(v[1]))


def _num(v):
    return ("%.4f" % v).rstrip("0").rstrip(".") or "0"


def _write_import(res: str, fname: str, is_normal: bool) -> None:
    """Write the .import sidecar.

    The engine adds a `uid=` line the first time it imports a texture, and
    dropping it would make Godot re-import (and churn every resource that
    references the file). Reuse whatever uid is already on disk, and keep LF
    line endings so the output does not depend on the host platform.
    """
    path = os.path.join(TEX_DIR, fname + ".import")
    prev = _read_import(path) if os.path.exists(path) else {}
    uid = prev.get("uid", "")
    if "normal_map" in prev:
        # 已经在盘上的 .import 一律沿用：引擎（或上一轮脚本）写进去的判定
        # 就是这张贴图的事实，脚本不翻它，否则每次跑都会触发重导。
        is_normal = prev["normal_map"]
    else:
        is_normal = is_normal or looks_like_normal(fname)
    invert_y = prev.get("invert_y", False)
    fix_border = prev.get("fix_border", not is_normal)
    h = md5_of_res(res)
    ctex = "res://.godot/imported/%s-%s.s3tc.ctex" % (fname, h)
    body = """[remap]

importer="texture"
type="CompressedTexture2D"
%s
path.s3tc="%s"
metadata={
"imported_formats": ["s3tc_bptc"],
"vram_texture": true
}

[deps]

source_file="%s"
dest_files=["%s"]

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/uastc_level=0
compress/rdo_quality_loss=0.0
compress/hdr_compression=1
compress/normal_map=%d
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/channel_remap/red=0
process/channel_remap/green=1
process/channel_remap/blue=2
process/channel_remap/alpha=3
process/fix_alpha_border=%s
process/premult_alpha=false
process/normal_map_invert_y=%s
process/hdr_asrgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=0
""" % (uid if uid else "", ctex, res, ctex, 1 if is_normal else 0,
       "true" if fix_border else "false", "true" if invert_y else "false")
    # godot spells this key with an underscore
    body = body.replace("process/hdr_asrgb", "process/hdr_as_srgb")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(body)


def _write_tres(path, subres, entries, res_of) -> None:
    ext = []
    seen = {}
    for sid, m in subres:
        for label in ("albedo", "normal", "emission"):
            t = m["tex"].get(label)
            if not t:
                continue
            key = "%s @%d" % (t["name"], t["pid"])
            res = res_of[key][0]
            if res not in seen:
                seen[res] = "tex_%d" % len(seen)
                ext.append((seen[res], res))

    lines = ['[gd_resource type="Resource" script_class="LevelMaterialLib" format=3]', ""]
    lines.append('[ext_resource type="Script" path="res://games/duckov/scripts/level_material_lib.gd" id="1_lib"]')
    for eid, res in ext:
        lines.append('[ext_resource type="Texture2D" path="%s" id="%s"]' % (res, eid))
    lines.append("")
    for sid, m in subres:
        lines.append('[sub_resource type="StandardMaterial3D" id="%s"]' % sid)
        t = m["tex"]
        for label, prop in (("albedo", "albedo_texture"),
                            ("normal", "normal_texture"),
                            ("emission", "emission_texture")):
            info = t.get(label)
            if not info:
                continue
            res = res_of["%s @%d" % (info["name"], info["pid"])][0]
            lines.append("%s = ExtResource(\"%s\")" % (prop, seen[res]))
        if t.get("normal"):
            lines.append("normal_enabled = true")
            bs = m.get("bump_scale")
            lines.append("normal_scale = %s" % (_num(bs) if bs else "1.0"))
        if t.get("emission"):
            # Unity 的 _E 是「发光遮罩」，由 Unity 自己的 shader 决定哪里亮；
            # AssetStudio 导出的图大片是纯白，Godot 没有配套 shader，会把整张图
            # 当成实际发光色叠加。100 区域实拍里 #28/#48/#90 三处纯白无纹理大块
            # 就是这么来的：关掉 emission 后三处 flat_ratio 全部归零，而关高光/
            # 压 albedo 底色都无效。占位材质不还原这一通道。
            # 贴图引用保留（避免删贴图触发全量重导），只显式关掉自发光。
            lines.append("emission_enabled = false")
            lines.append("emission = Color(0, 0, 0, 1)")
        col = m.get("color") or [1.0, 1.0, 1.0, 1.0]
        r, g_, b = col[:3]
        a = col[3] if len(col) > 3 else 1.0
        # 纯白半透明玻璃也必须写 albedo_color，否则 alpha 没地方落；
        # alpha 不能再硬写成 1，Unity 的 0.7725 玻璃会变成不透明灰板。
        if any(abs(c - 1.0) > 1e-4 for c in (r, g_, b)) or a < 0.99 or not t.get("albedo"):
            lines.append("albedo_color = Color(%s, %s, %s, %s)" % (
                _num(r), _num(g_), _num(b), _num(a)))
        if a < 0.99:
            lines.append("transparency = 1")
        met = m.get("metallic")
        if met is not None:
            lines.append("metallic = %s" % _num(met))
        sm = m.get("smooth")
        if sm is not None:
            lines.append("roughness = %s" % _num(max(0.02, 1.0 - sm)))
        uv = m.get("uv_scale")
        if uv and (abs(uv[0] - 1.0) > 1e-4 or abs(uv[1] - 1.0) > 1e-4):
            lines.append("uv1_scale = %s" % _gvec(uv))
        lines.append("")
    lines.append("[resource]")
    lines.append('script = ExtResource("1_lib")')
    lines.append("keys = PackedStringArray(%s)" % ", ".join(
        '"%s"' % g.replace('"', '\\"') for g, _ in entries))
    lines.append("materials = [%s]" % ", ".join(
        'SubResource("%s")' % sid for _, sid in entries))
    lines.append("")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))


LIB_GD = '''class_name LevelMaterialLib
extends Resource
## Level material library: obj basename -> StandardMaterial3D.
##
## Generated by tools/_level_mat_build.py from the Unity asset chain
## (MeshRenderer -> Material -> Texture2D), because the AssetStudio obj
## export drops mtl and every imported mesh lands in Godot untextured.

@export var keys: PackedStringArray = PackedStringArray()
@export var materials: Array[Material] = []

var _map: Dictionary = {}


func _ready() -> void:
\tbuild()


func build() -> void:
\tif _map.size() == keys.size() and keys.size() > 0:
\t\treturn
\t_map.clear()
\tfor i in keys.size():
\t\t_map[keys[i]] = materials[i]


## res_path is the mesh resource path, e.g.
## "res://games/duckov/art/level/meshes/SM_Wall_01_4 @83.obj"
func for_mesh(res_path: String) -> Material:
\tbuild()
\tif res_path == "" or _map.is_empty():
\t\treturn null
\treturn _map.get(res_path.get_file().get_basename()) as Material
'''


def _write_lib_gd() -> None:
    p = os.path.join(GAME_DIR, "scripts", "level_material_lib.gd")
    with open(p, "w", encoding="utf-8") as f:
        f.write(LIB_GD)
    print("wrote %s" % p)

if __name__ == "__main__":
    raise SystemExit(main())
