"""扫描 Unity 原始资源里的角色材质，打印它们真实的贴图槽位。

用法:
  python tools/_unity_char_mat.py <asset文件> [关键字 ...]
示例:
  python tools/_unity_char_mat.py resources.assets Mat_Clothes_LV4 Mat_Helmet_LV3
"""
import os
import sys
import time

import UnityPy

GAME = r"D:\SteamLibrary\steamapps\common\Escape from Duckov\Duckov_Data"


def tex_of(env_ptr):
    if env_ptr is None or getattr(env_ptr, "path_id", 0) == 0:
        return None
    try:
        t = env_ptr.read()
    except Exception as exc:  # noqa: BLE001
        return "ERR:%s" % exc
    return "%s @%d" % (getattr(t, "m_Name", "") or "?", int(env_ptr.path_id))


def main() -> int:
    args = sys.argv[1:]
    src = args[0] if args else "resources.assets"
    if not os.path.isabs(src):
        src = os.path.join(GAME, src)
    keys = [k.lower() for k in args[1:]] or ["clothes", "helmet", "duck"]

    env = UnityPy.load(src)
    t0 = time.time()
    hits = 0
    for obj in env.objects:
        if obj.type.name != "Material":
            continue
        try:
            m = obj.read()
        except Exception:  # noqa: BLE001
            continue
        name = m.m_Name or ""
        low = name.lower()
        if not any(k in low for k in keys):
            continue
        hits += 1
        sp = m.m_SavedProperties
        shader = ""
        try:
            shader = m.m_Shader.read().m_Name
        except Exception:  # noqa: BLE001
            pass
        print("== %s @%d  shader=%s" % (name, obj.path_id, shader))
        flo = {k: v for k, v in sp.m_Floats}
        col = {k: v for k, v in sp.m_Colors}
        for k in ("_Color", "_BaseColor", "_Tint"):
            if k in col:
                c = col[k]
                print("   color %s=(%.3f,%.3f,%.3f,%.3f)" % (k, c.r, c.g, c.b, c.a))
        for k in ("_BumpScale", "_Glossiness", "_Smoothness", "_Metallic", "_OcclusionStrength"):
            if k in flo:
                print("   float %s=%s" % (k, flo[k]))
        for k, v in sp.m_TexEnvs:
            t = tex_of(v.m_Texture)
            if t is None:
                continue
            print("   tex   %-22s -> %s" % (k, t))
    print("-- 命中 %d 个材质，用时 %.1fs" % (hits, time.time() - t0))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
