"""把 unity_level34_materials.json 对到 art/level/meshes 里的 obj 上，统计覆盖率。"""
import json
import os
import re

LEVEL_DIR = r"D:\GodotProject\warducks\games\duckov\art\level\meshes"
DATA = r"D:\GodotProject\warducks\games\duckov\data\unity_level34_materials.json"
RENDER_SCN = r"D:\GodotProject\warducks\games\duckov\scenes\level34_render.scn"
MODELS_ALL = r"D:\GodotProject\GodotAssetPreview\duckov\models"
TEX_SRC = r"D:\GodotProject\GodotAssetPreview\duckov\textures"

meshes = json.load(open(DATA, encoding="utf-8"))
objs = {os.path.splitext(f)[0]
        for f in os.listdir(LEVEL_DIR) if f.lower().endswith(".obj")}

# 渲染场景里真正用到的分组名
raw = open(RENDER_SCN, "rb").read().decode("utf-8", "ignore")
scn_names = set(re.findall(r"[ -~]{4,200}?\.obj", raw))

used = sorted(m for m in objs if any(m + ".obj" in s for s in scn_names))
print("art/level/meshes 的 obj : %d" % len(objs))
print("渲染场景用到的分组     : %d" % len(used))

hit_tex = 0
miss = []
no_tex = []
for name in used:
    e = meshes.get(name)
    if e is None:
        miss.append(name)
        continue
    if any(m["tex"] for m in e["materials"]):
        hit_tex += 1
    else:
        no_tex.append(name)

print("能在 Unity 链里查到     : %d" % (len(used) - len(miss)))
print("其中带贴图的           : %d" % hit_tex)
print("查不到的               : %d" % len(miss))
print("查到但材质无贴图       : %d" % len(no_tex))
for n in miss[:15]:
    print("   miss: %s" % n)

# 贴图 png 能不能在已导出的 textures 里按 <name> @<pid> 找到
tex_index = {}
for f in os.listdir(TEX_SRC):
    if f.lower().endswith(".png"):
        tex_index[os.path.splitext(f)[0]] = f

need = {}
for name in used:
    e = meshes.get(name)
    if not e:
        continue
    for m in e["materials"]:
        for label, info in m["tex"].items():
            key = "%s @%d" % (info["name"], info["pid"])
            need[key] = (label, info["name"], info["pid"])

found = sum(1 for k in need if k in tex_index)
print("需要的贴图             : %d" % len(need))
print("已导出的 png 里能找到   : %d" % found)
missing_tex = [k for k in need if k not in tex_index][:15]
for k in missing_tex:
    print("   missing png: %s" % k)
# 抽样看看贴图命名/槽位，决定导入设置
import itertools
print("---- 抽样 ----")
for name in used[:12]:
    e = meshes.get(name)
    if not e:
        continue
    for m in e["materials"][:1]:
        t = m["tex"]
        print("%-46s mat=%-26s shader=%-30s %s" % (
            name[:46], m["mat"][:26], m["shader"][:30],
            ", ".join("%s=%s@%d" % (k, v["name"], v["pid"]) for k, v in t.items())))

# 多材质（子网格）比例
multi = [n for n in used if meshes.get(n) and len(meshes[n]["materials"]) > 1]
print("多材质网格: %d / %d" % (len(multi), len(used)))

# 需要的贴图按后缀分类
suffix = {}
for k, (label, nm, pid) in need.items():
    suffix.setdefault(label, 0)
    suffix[label] += 1
print("贴图槽位统计:", suffix)
