"""探针：确认 UnityPy 能否从 Duckov_Data/level34 里读出 MeshFilter/Mesh -> Material -> Texture 链。"""
import collections
import UnityPy

GAME = r"D:\SteamLibrary\steamapps\common\Escape from Duckov\Duckov_Data"
LEVEL = GAME + r"\level34"

env = UnityPy.load(LEVEL)


def tex_of(mat):
    out = {}
    try:
        te = mat.m_SavedProperties.m_TexEnvs
    except Exception:
        return out
    for e in te:
        slot = e[0] if isinstance(e, (list, tuple)) else getattr(e, "first", None)
        info = e[1] if isinstance(e, (list, tuple)) else getattr(e, "second", None)
        if slot is None:
            continue
        try:
            t = info.m_Texture.read()
            out[str(slot)] = (t.m_Name, t.path_id)
        except Exception as ex:
            out[str(slot)] = ("ERR:%s" % type(ex).__name__, None)
    return out


import json
import os
import re

TARGETS = ["SM_Barn_03_Floor_02", "SM_House_Warehouse_05_Wall", "SM_Paintboard_03",
           "SM_Shop_04_Wall_02", "SM_Stairs_02", "SM_Wall_01", "SM_Wall_02",
           "SM_Wall_03", "SM_WoodBench", "Test_Track2"]

data = json.load(open(r"D:\GodotProject\warducks\games\duckov\data\unity_level34_materials.json",
                      encoding="utf-8"))
known = sorted(data.keys())


def root(n: str) -> str:
    return re.sub(r"[_\s]*\d+$", "", n)


for t in TARGETS:
    r = root(t)
    cands = [k for k in known if root(k.split(" @")[0]) == r]
    sibs = [k for k in known if k.split(" @")[0] == t]
    print("%-30s root=%-26s same_name=%s  same_root=%s" % (
        t, r, sibs[:3], cands[:4]))
