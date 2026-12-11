"""把逃离鸭科夫解包出来的物品 dump 整理成一份干净的物品表（JSON）。

数据源全部在 D:\\RE 下，只读不写：
  * D:\\RE\\asdump\\Item_*.txt
        AssetStudio 导出的 Item MonoBehaviour（displayName / typeID / order /
        maxStackCount / value / quality / weight / tags / CustomData）
  * <预览工程>\\duckov\\data\\Items @4848.txt
        官方本地化表（key,English,中文），用来拿中文名和物品描述
  * D:\\RE\\out\\item_char_mods.json
        装备后加到角色身上的属性修饰，由 D:\\RE\\tools\\extract_item_mods.py
        从 AssetStudio 的完整 JSON dump（D:\\RE\\ASExport）里解出来：
        Item.modifiers -> ModifierDescriptionCollection，只保留 target =
        Character(2) 的那几条。这才是真正的护甲值 / 背包格数 / 负重加成。

dump 里能直接读到的：名字、单价、重量、堆叠上限、品质、耐久（MaxDurability）、
分类（tag 分组）。读不到的（容器格数、食物/药品的使用效果）在下面的 CAL_*
表里手工标定，并在注释里写清楚来源；护甲 / 头盔 / 背包这些装备件一律用
item_char_mods.json 里的真值，标定表只在缺数据时兜底。

用法：
  python item_scan.py                    # 用默认路径
  python item_scan.py <asdump> <loc> <out.json>
"""
import csv
import json
import os
import re
import struct
import sys

ASDUMP = r"D:\RE\asdump"
# 官方本地化表（Duckov_Data/StreamingAssets/Localization），中文名与物品描述都从这里来
LOC_EN_CN = r"D:\RE\Duckov\Duckov_Data\StreamingAssets\Localization\ChineseSimplified.csv"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data", "duckov_items.json")
# 装备 -> 角色属性修饰（真值）
CHAR_MODS = r"D:\RE\out\item_char_mods.json"

# ---------------------------------------------------------------- 分类

# item 的第一个 tag 的 pathID -> 分类。分组是 dump 里直接聚类出来的
# （见 D:\RE\scripts\tag_clusters.py），名字按组里的样本定的。
CATEGORY_BY_TAG = {
    76601: "ACCESSORY",   # Item_Grip_* / Muzzle_* / Scope_* ...
    76603: "ARMOR",       # Item_ArmorLV1..6
    76604: "BACKPACK",    # Item_BackpackLV1..5
    76605: "MATERIAL",    # 鱼饵 / 碎料
    76608: "BULLET",      # Item_Bullet_*
    76610: "OTHER",       # Item_Cash
    76614: "MATERIAL",    # 电脑零件
    76615: "MATERIAL",
    76616: "CONTAINER",   # Item_ContinerS/M/L / KeyRing / PaperBox
    76617: "FOOD",        # 作物
    76618: "MATERIAL",    # 日用品
    76626: "MATERIAL",    # 电子件
    76629: "WEAPON",      # 投掷物（Dynamite / Grenade）
    76630: "EQUIPMENT",   # 面罩
    76632: "FOOD",        # 鱼
    76640: "FOOD",
    76648: "MATERIAL",    # 宝石
    76666: "EQUIPMENT",   # 耳机
    76668: "HELMET",      # Item_HelmatLV*
    76669: "QUEST",       # 情报
    76670: "MEDIC",       # 注射器
    76671: "MATERIAL",
    76672: "KEY",
    76674: "MATERIAL",    # 奢侈品 / 值钱的杂物
    76676: "MATERIAL",
    76682: "MEDIC",       # 绷带 / 急救箱 / 药
    76683: "WEAPON",      # 近战（咸鱼 / 大剑 / 锤子）
    76693: "QUEST",       # 任务物品
    76696: "MATERIAL",    # 种子
    76702: "MATERIAL",    # 收藏品 / 贵重物
    76704: "KEY",         # 门禁卡 / 船票
    76708: "MATERIAL",    # 工具
    76709: "TOTEM",
    76711: "WEAPON",
}

# 这些组在我们的游戏里没有对应玩法，整组跳过（蓝图 / 墙纸 / 基座装饰 /
# 卡带 / 粪便 / 角色躯壳 / 手办）
SKIP_TAGS = {76606, 76607, 76611, 76612, 76641, 76684, 76697, 76698}

# 名字里带这些的一律跳过：模板、蓝图、研发图、敌人武器、测试件、任务道具中的道具模型
SKIP_NAME_PARTS = (
    "_Template", "Item_BP_", "Item_Print_", "Item_Formula_", "Item_EGun_",
    "Item_EnemyGun_", "Item_Enemy", "Item_Plant_", "Item_Test", "Item_Crop_1_",
    "Item_Quest_", "Item_NM_", "Item_Poop_", "Item_SnowBall", "Item_WaterBall",
)

# ---------------------------------------------------------------- 标定值

# 下面这三张表只是兜底：本体也确实存在没配 modifiers 的装备件（活动件 /
# Boss 专属件），那时候才用等级梯度估一个。凡是 item_char_mods.json 里有的
# 一律用真值，本体 LV1..LV6 的护甲就是 1..6（不是早年标定出来的 4/8/13/18）。
CAL_ARMOR = {1: 1.0, 2: 2.0, 3: 3.0, 4: 4.0, 5: 5.0, 6: 6.0}
CAL_HELMET = {1: 1.0, 2: 2.0, 3: 3.0, 4: 4.0, 5: 5.0, 6: 6.0}
# 背包：格数加成 + 负重上限加成（角色基准 10 格 / 45 kg）
CAL_BACKPACK = {1: (8, 5.0), 2: (12, 10.0), 3: (17, 15.0), 4: (23, 22.0), 5: (30, 30.0)}
# 容器格数
CAL_CONTAINER = {
    "Item_ContinerS": (9, 3, []),
    "Item_ContinerM": (16, 4, []),
    "Item_ContinerL": (25, 5, []),
    "Item_PaperBox": (4, 2, []),
    "Item_KeyRing": (8, 4, ["KEY"]),
    "Item_InjectionBag": (6, 3, ["MEDIC"]),
}
# 面罩 / 耳机本体基本不给属性，缺数据时就用这一条兜底（面罩 +1 护甲）。
CAL_FACEMASK_ARMOR = 1.0

# ModifierType：0 = Add，100 = PercentageAdd，200 = PercentageMultiply
MOD_TYPE_NAME = {0: "add", 100: "pct_add", 200: "pct_mul"}

# 使用效果：只标定叫得出名字的那一批，剩下的按分类走默认值。
CAL_USE = {
    "Item_Apple": (0, 10, 8), "Item_Banana": (0, 12, 4), "Item_BeanCan": (0, 30, -5),
    "Item_Biscuit": (0, 18, -4), "Item_TunaCan_1": (0, 28, 6), "Item_TunaCan_2": (0, 32, 2),
    "Item_Candy": (0, 8, 0), "Item_Cake": (0, 25, -6), "Item_Carrot": (0, 8, 6),
    "Item_Water": (0, 0, 40), "Item_Vodka": (0, 5, -20), "Item_Cigarette": (0, 0, 0),
    "Item_Bandage": (12, 0, 0), "Item_FirstAidKit_S": (25, 0, 0),
    "Item_FirstAidKit_M": (45, 0, 0), "Item_FirstAidKit_L": (80, 0, 0),
    "Item_Aspirin": (8, 0, 0), "Item_AED": (100, 0, 0), "Item_Drugs": (30, 0, 0),
}
# 分类默认：食物补能量 / 水分，药品回血，注射器回得少但要花时间
CAL_USE_DEFAULT = {"FOOD": (0, 12, 6), "MEDIC": (20, 0, 0), "MATERIAL": (0, 0, 0)}

# 图标上那 1~2 个字
ICON_BY_CAT = {
    "WEAPON": "枪", "ACCESSORY": "配", "ARMOR": "甲", "HELMET": "盔",
    "BACKPACK": "包", "BULLET": "弹", "EQUIPMENT": "装", "FOOD": "食",
    "MEDIC": "药", "TOTEM": "腾", "CONTAINER": "箱", "MATERIAL": "材",
    "KEY": "钥", "QUEST": "任", "OTHER": "杂",
}

# 已经写死在 main.gd / 战利品表里的 id，这里把鸭科夫原物品对上去
ID_OVERRIDE = {
    "Item_MetalSlice": "mat_scrap",
    "Item_ElectricParts": "mat_electric",
    "Item_fiber": "mat_cloth",
    "Item_Water": "drink_water",
    "Item_FirstAidKit_M": "med_medkit",
    "Item_Key_GroundZero_Storage": "key_groundzero_storage",
}

# ---------------------------------------------------------------- 解析

RE_NAME = re.compile(r'string displayName = "(.*)"')
RE_INT = re.compile(r"SInt32 (\w+) = (-?\d+)")
RE_WEIGHT = re.compile(r"float weight = (-?[\d.eE+]+)")
RE_BYTE = re.compile(r"UInt8 data = (\d+)")


def parse_custom_data(lines, start):
    """CustomData 是 key + dataType + Byte[]，4 字节按 float 读。"""
    out = {}
    i = start
    while i < len(lines):
        line = lines[i]
        km = re.search(r'string key = "([^"]*)"', line)
        if km:
            key = km.group(1)
            dtype = 1
            blob = []
            j = i + 1
            while j < len(lines) and j < i + 24:
                dm = re.search(r"SInt32 dataType = (-?\d+)", lines[j])
                if dm:
                    dtype = int(dm.group(1))
                bm = RE_BYTE.search(lines[j])
                if bm:
                    blob.append(int(bm.group(1)))
                if "bool display" in lines[j]:
                    break
                j += 1
            if len(blob) >= 4:
                raw = bytes(blob[:4])
                if dtype == 1:
                    out[key] = round(struct.unpack("<f", raw)[0], 3)
                else:
                    out[key] = struct.unpack("<i", raw)[0]
            i = j
        i += 1
    return out


def parse_item(text):
    m = RE_NAME.search(text)
    if not m or m.group(1) == "":
        return None
    rec = {"displayName": m.group(1)}
    for key, val in RE_INT.findall(text):
        rec[key] = int(val)
    m = RE_WEIGHT.search(text)
    rec["weight"] = float(m.group(1)) if m else 0.0
    lines = text.splitlines()
    for i, line in enumerate(lines):
        if "CustomDataCollection constants" in line:
            rec["constants"] = parse_custom_data(lines, i)
        elif "CustomDataCollection variables" in line:
            rec["variables"] = parse_custom_data(lines, i)
        elif line.strip() == "TagCollection tags":
            ids = []
            for l2 in lines[i:i + 400]:
                pm = re.search(r"SInt64 m_PathID = (\d+)", l2)
                if pm:
                    ids.append(int(pm.group(1)))
                elif ids and (l2.startswith("\tPPtr<") or l2.startswith("\tSInt32")
                              or l2.startswith("\tstring") or l2.startswith("\tbool")):
                    break
            rec["tags"] = ids
    return rec


def load_localization(path):
    """key -> (中文名, 描述)。

    官方 CSV 是 `key,value,version,sheet`，预览工程里导出的旧表是
    `key,English,中文`，两种都认。
    """
    name, desc = {}, {}
    if not os.path.exists(path):
        return name, desc
    value_col = 1
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for row in csv.reader(f):
            if len(row) < 2:
                continue
            if row[0] == "key" and "sheet" in row:
                value_col = 1
                continue
            if row[0] == "key" and len(row) >= 3:
                value_col = 2
                continue
            key = row[0]
            val = row[value_col] if len(row) > value_col else ""
            if key.endswith("_Desc"):
                desc[key[:-5]] = val
            else:
                name[key] = val
    return name, desc


def load_char_mods(path):
    """物品名 -> 装备后加到角色身上的属性修饰（真值）。

    [{"key": "BodyArmor", "type": 0, "value": 2.0}, ...]
    type 用 `MOD_TYPE_NAME` 翻成 add / pct_add / pct_mul，Godot 侧直接喂给
    CharStatMod。没有这条的就说明本体没给它配装备属性（装饰件 / 活动件）。
    """
    if not os.path.exists(path):
        print("!! 读不到 %s，装备属性退回标定值" % path)
        return {}
    with open(path, "r", encoding="utf-8") as f:
        raw = json.load(f)
    out = {}
    for name, mods in raw.items():
        out[name] = [{"key": m["key"], "type": MOD_TYPE_NAME.get(int(m["type"]), "add"),
                      "value": float(m["value"])} for m in mods]
    return out


def mods_value(mods, key, default=0.0):
    for m in mods or []:
        if m["key"] == key:
            return float(m["value"])
    return default


def snake(name):
    """Item_ArmorLV3_Cold -> armor_lv3_cold"""
    s = name[5:] if name.startswith("Item_") else name
    s = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", "_", s)
    s = re.sub(r"(?<=[A-Z])(?=[A-Z][a-z])", "_", s)
    return re.sub(r"[^A-Za-z0-9]+", "_", s).strip("_").lower()


def level_of(name, prefix):
    m = re.search(prefix + r"(\d)", name)
    return int(m.group(1)) if m else 0


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else ASDUMP
    loc = sys.argv[2] if len(sys.argv) > 2 else LOC_EN_CN
    out = sys.argv[3] if len(sys.argv) > 3 else OUT

    loc_name, loc_desc = load_localization(loc)
    char_mods = load_char_mods(CHAR_MODS)
    print("char mods:", len(char_mods))

    raw = {}
    for fn in sorted(os.listdir(src)):
        if not (fn.startswith("Item_") and fn.endswith(".txt")):
            continue
        with open(os.path.join(src, fn), "r", encoding="utf-8", errors="replace") as f:
            text = f.read()
        if "string displayName" not in text:
            continue
        rec = parse_item(text)
        if rec is None:
            continue
        key = rec["displayName"]
        # 同一件东西在不同序列化文件里会出现多次，留 typeID 最小的那份（本体）
        if key not in raw or rec.get("typeID", 1 << 30) < raw[key].get("typeID", 1 << 30):
            raw[key] = rec

    items = []
    skipped = {}
    for name, rec in sorted(raw.items()):
        tags = rec.get("tags") or []
        first = tags[0] if tags else 0
        if first in SKIP_TAGS:
            skipped["tag%d" % first] = skipped.get("tag%d" % first, 0) + 1
            continue
        if any(p in name for p in SKIP_NAME_PARTS):
            skipped["name"] = skipped.get("name", 0) + 1
            continue
        cat = CATEGORY_BY_TAG.get(first)
        if cat is None:
            skipped["nocat%d" % first] = skipped.get("nocat%d" % first, 0) + 1
            continue

        # 本地化表里没有名字的大多是内部件 / 活动件 / 敌人专属件，一律跳过
        if name not in loc_name:
            skipped["noname"] = skipped.get("noname", 0) + 1
            continue
        # 容器：名字优先，tag 可能落在"注射器"那组里
        if name in CAL_CONTAINER:
            cat = "CONTAINER"

        cn = loc_name[name]
        if cn == "":
            cn = name.replace("Item_", "").replace("_", " ")
        item = {
            "src": name,
            "id": "",
            "name": cn,
            "desc": loc_desc.get(name, ""),
            "cat": cat,
            "quality": min(max(rec.get("quality", 1), 1), 5),
            "value": max(rec.get("value", 1), 1),
            "weight": round(max(rec.get("weight", 0.1), 0.0), 3),
            "stack": max(rec.get("maxStackCount", 1), 1),
            "order": rec.get("order", 0),
            "type_id": rec.get("typeID", 0),
            "tags": [cat],
        }
        # 耐久只给装备件：护甲 / 头盔 / 背包 / 面罩 / 武器。
        # 药品上那个 MaxDurability 是"还能用几次"，我们的消耗品走 use_cost，不重复建模。
        if cat in ("ARMOR", "HELMET", "BACKPACK", "EQUIPMENT", "WEAPON"):
            dur = (rec.get("constants") or {}).get("MaxDurability", 0.0)
            if dur and dur > 0:
                item["durability"] = float(dur)

        # ---- id
        if name in ID_OVERRIDE:
            item["id"] = ID_OVERRIDE[name]
        elif cat == "ARMOR" and "ArmorLV" in name:
            lv = level_of(name, "ArmorLV")
            item["id"] = "armor_lv%d" % lv if name == "Item_ArmorLV%d" % lv \
                else "armor_lv%d_%s" % (lv, snake(name).split("armor_lv%d_" % lv)[-1])
        elif cat == "HELMET" and "HelmatLV" in name:
            lv = level_of(name, "HelmatLV")
            item["id"] = "helmet_lv%d" % lv if name == "Item_HelmatLV%d" % lv \
                else "helmet_lv%d_%s" % (lv, snake(name).split("helmat_lv%d_" % lv)[-1])
        elif cat == "BACKPACK" and "BackpackLV" in name:
            lv = level_of(name, "BackpackLV")
            item["id"] = "backpack_lv%d" % lv
        elif name in CAL_CONTAINER:
            item["id"] = {"Item_ContinerS": "container_s", "Item_ContinerM": "container_m",
                          "Item_ContinerL": "container_l", "Item_PaperBox": "container_paper_box",
                          "Item_KeyRing": "container_key_ring",
                          "Item_InjectionBag": "container_injection_bag"}[name]
        elif cat == "KEY":
            item["id"] = "key_" + snake(name).replace("key_", "", 1)
        elif cat == "MEDIC":
            base = snake(name).replace("first_aid_kit_", "medkit_")
            item["id"] = base if base.startswith("med") else "med_" + base
        elif cat == "FOOD":
            item["id"] = ("drink_" if name in ("Item_Water",) or "Water" in name else "food_") \
                + snake(name)
        elif cat == "BULLET":
            item["id"] = "bullet_" + snake(name).replace("bullet_", "", 1)
        elif cat == "WEAPON":
            item["id"] = "wpn_" + snake(name)
        elif cat == "ACCESSORY":
            item["id"] = "acc_" + snake(name)
        elif cat == "TOTEM":
            item["id"] = "totem_" + snake(name).replace("totem_", "", 1)
        elif cat == "MATERIAL":
            item["id"] = "mat_" + snake(name)
        elif cat == "EQUIPMENT":
            item["id"] = "equip_" + snake(name)
        else:
            item["id"] = "misc_" + snake(name)

        # ---- 装备 / 效果
        # 本体里"穿上去加什么属性"整份写在 Item.modifiers 里，直接用真值；
        # 只有本体没配的才退回 CAL_* 的等级梯度。
        real = char_mods.get(name)
        if cat == "ARMOR":
            lv = level_of(name, "ArmorLV")
            item["equip_slot"] = "ARMOR"
            if real is None:
                real = [{"key": "BodyArmor", "type": "add",
                         "value": CAL_ARMOR.get(lv, 1.0)}]
        elif cat == "HELMET":
            lv = level_of(name, "HelmatLV")
            item["equip_slot"] = "HELMET"
            if real is None:
                real = [{"key": "HeadArmor", "type": "add",
                         "value": CAL_HELMET.get(lv, 1.0)}]
        elif cat == "BACKPACK":
            lv = level_of(name, "BackpackLV")
            cap, wb = CAL_BACKPACK.get(lv, (8, 5.0))
            item["equip_slot"] = "BACKPACK"
            if real is None:
                real = [{"key": "InventoryCapacity", "type": "add", "value": float(cap)},
                        {"key": "MaxWeight", "type": "add", "value": wb}]
        elif cat == "EQUIPMENT":
            # 面罩 / 耳机：装备槽用名字区分
            if "Headset" in name:
                item["equip_slot"] = "HEADSET"
            else:
                item["equip_slot"] = "FACEMASK"
                if real is None:
                    real = [{"key": "HeadArmor", "type": "add",
                             "value": CAL_FACEMASK_ARMOR}]
        if real:
            item["mods"] = real
            # 老字段照旧导出，UI 和没读 mods 的地方照样能用，且永远和 mods 一致
            armor = mods_value(real, "BodyArmor") or mods_value(real, "HeadArmor")
            if armor:
                item["armor"] = armor
            cap = mods_value(real, "InventoryCapacity")
            if cap:
                item["capacity"] = int(round(cap))
            wb = mods_value(real, "MaxWeight")
            if wb:
                item["weight_bonus"] = wb
            mv = mods_value(real, "Moveability")
            if mv:
                item["move_speed"] = mv
        if name in CAL_CONTAINER:
            cap, cols, cats = CAL_CONTAINER[name]
            item["container"] = {"cap": cap, "cols": cols, "cats": cats}
        elif cat in CAL_USE_DEFAULT:
            heal, energy, water = CAL_USE.get(name, CAL_USE_DEFAULT[cat])
            if heal or energy or water:
                item["use"] = {"heal": heal, "energy": energy, "water": water,
                               "time": 2.5 if cat == "MEDIC" else 1.0}

        if cat == "KEY":
            item["bound"] = True
        if name == "Item_Cash":
            item["id"] = "cash"
            item["tags"].append("Money")
            item["stack"] = 1000000
        item["icon"] = ICON_BY_CAT.get(cat, "杂")
        items.append(item)

    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        json.dump(items, f, ensure_ascii=False, indent=1)

    by_cat = {}
    for it in items:
        by_cat[it["cat"]] = by_cat.get(it["cat"], 0) + 1
    print("raw=%d kept=%d" % (len(raw), len(items)))
    print("by cat:", json.dumps(by_cat, ensure_ascii=False))
    print("skipped:", json.dumps(skipped, ensure_ascii=False))
    print("wrote", out)


if __name__ == "__main__":
    main()
