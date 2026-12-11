"""从 Unity 原文件抽出 level34 的 网格 -> 材质 -> 贴图 引用链。

Godot 侧的 obj 是 AssetStudio 按 "<网格名> @<PathID>.obj" 命名的，所以这里的 key
用同样的格式，方便直接对上 art/level/meshes 里的文件。

用法:
  python tools/_unity_mat_dump.py [关卡号]
输出:
  games/duckov/data/unity_level<N>_materials.json
"""
import json
import os
import sys
import time
import collections

import UnityPy

GAME = r"D:\SteamLibrary\steamapps\common\Escape from Duckov\Duckov_Data"
OUT_DIR = r"D:\GodotProject\warducks\games\duckov\data"

ALBEDO_SLOTS = ("_MainTex", "_BaseMap", "_BaseColorMap", "_Albedo")
NORMAL_SLOTS = ("_BumpMap", "_NormalMap", "_NormalTex", "_Normal")
MASK_SLOTS = ("_MetallicGlossMap", "_MaskMap", "_MRAMap", "_MMOR", "_MetallicSmoothness")
EMISSION_SLOTS = ("_EmissionMap", "_EmissionTex", "_EmissiveMap")
OCCLUSION_SLOTS = ("_OcclusionMap", "_AOMap")


def pick(props, names):
    for n in names:
        for k, v in props:
            if k == n:
                return v
    return None


def tex_info(ptr):
    """PPtr(Texture2D) -> (名字, path_id)；空的返回 None。"""
    if ptr is None or getattr(ptr, "path_id", 0) == 0:
        return None
    try:
        t = ptr.read()
    except Exception:
        return None
    return {"name": getattr(t, "m_Name", "") or "", "pid": int(ptr.path_id)}


def mat_info(ptr):
    try:
        m = ptr.read()
    except Exception:
        return None
    sp = m.m_SavedProperties
    texenvs = list(sp.m_TexEnvs)
    colors = list(sp.m_Colors)
    floats = list(sp.m_Floats)
    shader = ""
    try:
        shader = m.m_Shader.read().m_Name
    except Exception:
        pass
    col = pick(colors, ("_Color", "_BaseColor", "_Tint"))
    out = {
        "mat": m.m_Name,
        "mat_pid": int(ptr.path_id),
        "shader": shader,
        "color": [col.r, col.g, col.b, col.a] if col is not None else None,
        "smooth": pick(floats, ("_Glossiness", "_Smoothness")),
        "metallic": pick(floats, ("_Metallic",)),
        "bump_scale": pick(floats, ("_BumpScale",)),
        "uv_scale": None,
        "tex": {},
    }
    te = pick(texenvs, ("_MainTex", "_BaseMap"))
    if te is not None and hasattr(te, "m_Scale"):
        out["uv_scale"] = [te.m_Scale.x, te.m_Scale.y]
    slots_used = {}
    for label, slots in (
        ("albedo", ALBEDO_SLOTS),
        ("normal", NORMAL_SLOTS),
        ("mask", MASK_SLOTS),
        ("emission", EMISSION_SLOTS),
        ("occlusion", OCCLUSION_SLOTS),
    ):
        for s in slots:
            env0 = pick(texenvs, (s,))
            if env0 is None:
                continue
            info = tex_info(env0.m_Texture)
            if info:
                out["tex"][label] = info
                slots_used[label] = s
                break
    out["slots"] = slots_used
    return out


def main() -> int:
    level = sys.argv[1] if len(sys.argv) > 1 else "34"
    src = os.path.join(GAME, "level" + level)
    env = UnityPy.load(src)
    meshes = {}
    stats = collections.Counter()
    t0 = time.time()
    for obj in env.objects:
        tn = obj.type.name
        if tn not in ("MeshRenderer", "SkinnedMeshRenderer"):
            continue
        stats["renderer"] += 1
        try:
            d = obj.read()
        except Exception:
            stats["renderer_fail"] += 1
            continue
        mesh_ptr = d.m_Mesh if tn == "SkinnedMeshRenderer" else None
        if mesh_ptr is None:
            try:
                mesh_ptr = d.m_GameObject.read().m_MeshFilter.read().m_Mesh
            except Exception:
                stats["meshfilter_fail"] += 1
                continue
        if getattr(mesh_ptr, "path_id", 0) == 0:
            stats["mesh_null"] += 1
            continue
        try:
            mesh = mesh_ptr.read()
        except Exception:
            stats["mesh_read_fail"] += 1
            continue
        key = "%s @%d" % (mesh.m_Name, mesh_ptr.path_id)
        entry = meshes.get(key)
        if entry is None:
            submeshes = len(getattr(mesh, "m_SubMeshes", []) or [])
            entry = {"mesh": mesh.m_Name, "pid": int(mesh_ptr.path_id),
                     "submeshes": submeshes, "uses": 0, "materials": []}
            meshes[key] = entry
            for mp in d.m_Materials:
                mi = mat_info(mp)
                if mi:
                    entry["materials"].append(mi)
        entry["uses"] += 1

    out = os.path.join(OUT_DIR, "unity_level%s_materials.json" % level)
    with open(out, "w", encoding="utf-8") as f:
        json.dump(meshes, f, ensure_ascii=False, indent=1)
    with_tex = sum(1 for v in meshes.values()
                   if any(m["tex"] for m in v["materials"]))
    print("关卡 level%s" % level)
    print("  renderers=%d  唯一网格=%d  有贴图的网格=%d" % (
        stats["renderer"], len(meshes), with_tex))
    print("  失败: %s" % dict(stats))
    print("  用时 %.1fs" % (time.time() - t0))
    print("  输出 %s" % out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
