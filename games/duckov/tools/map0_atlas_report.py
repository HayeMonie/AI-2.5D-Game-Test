#!/usr/bin/env python3
"""MAP.0 / M-16 —— 视觉对拍图集：原作 vs Warducks 并列 + SSIM / ΔE 报告。

待做清单 M-16 要的是「每图 20 个固定机位，原作 vs Warducks 并列 + SSIM/ΔE 报告，
报告可一键生成」。机位那半截 `map0_shots.gd` 已经解决（换 id 就出 20 张），
差的是**原作侧怎么进来、进来之后怎么比、比完报告长什么样**——本脚本管这三件事。

四种模式：
  report（默认）  出并列图 + 报告：
      python map0_atlas_report.py --level m0synth
      python map0_atlas_report.py --a <warducks图集目录> --b <原作图集目录> --out <输出目录>
      python map0_atlas_report.py --all                      # 所有有图集的图
  init-ref       给录制侧生成 atlas_ref.json 骨架（含 20 个机位的期望值）：
      python map0_atlas_report.py --init-ref --level m0synth
  ingest         把一堆任意命名的原作截图按机位归档成规范目录：
      python map0_atlas_report.py --ingest --level m0synth --src <dir> --pattern "f%02d.png"
      python map0_atlas_report.py --ingest --level m0synth --src <dir> --map 0=a.png,1=b.png
  selftest       校验 SSIM / ΔE / 分区 / 尺寸归一化本身没写错：
      python map0_atlas_report.py --selftest

判据与 `map0_shot_cmp.py` 一致（SSIM >= 0.90 且 ΔE(mean) <= 5.0），度量函数直接
复用那个模块，不写第二份实现。

三种「没得比」的情况都判跳过、不判红——对拍的前提是两侧都有图，产物没生成不是
关卡的错，不该把 CI 打红：
  缺 Warducks 图集  -> SKIP（先跑 map0_shots.gd，要 GPU）
  缺原作图集   -> SKIP（等 REF.2 收录，用 --init-ref 拿骨架）
  机位不齐     -> PARTIAL（默认判红，--allow-partial 才放过）
退出码：0 PASS / PARTIAL(允许) / SKIP；1 FAIL；2 参数或输入不对。
"""

import argparse
import io
import json
import os
import re
import shutil
import sys
from datetime import datetime

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import map0_shot_cmp as mcmp  # noqa: E402

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:
    pass

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "..", "..", ".."))
OUT_LEVELS = os.path.join(ROOT, "tools", "_out", "level")
REF_ATLAS = os.path.join(ROOT, "docs", "ref", "capture", "atlas")

SSIM_MIN = 0.90
DE_MAX = 5.0
POSE_TOL = 5.0      # 原作侧声明的焦点与 Warducks 焦点允许差（米）
FOV_TOL = 5.0       # 视场角允许差（度）
POSE_COUNT = 20

REGION_NAMES = ["上左", "上中", "上右", "中左", "中心", "中右", "下左", "下中", "下右"]

## 度量自检的计数，run_ci 要把「自检 19/19」并进门禁那一行里
SELFTEST = {"total": 0, "pass": 0}


# ---------------------------------------------------------------- 图集定位
def warducks_atlas_dir(level, tag=""):
    return os.path.join(OUT_LEVELS, level, "shots%s" % tag)


def ref_atlas_dir(level):
    return os.path.join(REF_ATLAS, level)


def levels_with_atlas():
    """所有已经出过 Warducks 图集的图（tools/_out/level/<id>/shots 存在）。"""
    out = []
    if not os.path.isdir(OUT_LEVELS):
        return out
    for n in sorted(os.listdir(OUT_LEVELS)):
        if os.path.isdir(os.path.join(OUT_LEVELS, n, "shots")):
            out.append(n)
    return out


def shot_files(d):
    """按 shot_00.png .. 顺序取图集文件；一张都没有返回空。"""
    out = []
    for i in range(1000):
        p = os.path.join(d, "shot_%02d.png" % i)
        if not os.path.isfile(p):
            break
        out.append(p)
    return out


def load_json(path):
    if not os.path.isfile(path):
        return None
    try:
        with io.open(path, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None


def write_json(path, data):
    d = os.path.dirname(path)
    if d and not os.path.isdir(d):
        os.makedirs(d, exist_ok=True)
    with io.open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(data, ensure_ascii=False, indent="\t"))
        f.write("\n")


# ---------------------------------------------------------------- 原作侧配对
def ref_pose_files(ref_dir):
    """原作侧机位 -> 文件。

    三种写法都认，按优先级：
      1. atlas_ref.json 的 poses（显式映射，最靠谱，录屏抽帧命名是乱的）
      2. shot_NN.png（规范命名）
      3. ref_NN.png（手工截图常用）
    """
    files = {}
    pose_meta = {}
    ref_json = load_json(os.path.join(ref_dir, "atlas_ref.json")) or {}
    for k, v in (ref_json.get("poses") or {}).items():
        try:
            idx = int(k)
        except Exception:
            continue
        if isinstance(v, str):
            files[idx] = os.path.join(ref_dir, v)
        elif isinstance(v, dict) and v.get("file"):
            files[idx] = os.path.join(ref_dir, v["file"])
            pose_meta[idx] = v
    if not files:
        # 这里不按「第一个断了就停」扫：原作侧经常是先录了 12 个机位、中间漏了 2 个，
        # 断号就停会把后面录好的也一起判成缺失，报出来的缺口是假的。
        for pat in ("shot_%02d.png", "ref_%02d.png"):
            hit = {}
            for i in range(1000):
                p = os.path.join(ref_dir, pat % i)
                if os.path.isfile(p):
                    hit[i] = p
            if hit:
                files = hit
                break
    return files, pose_meta, ref_json


def fit_image(arr, target_wh, mode):
    """把 numpy RGB 数组对齐到目标尺寸。

    resize：直接缩放（分辨率不同但取景相同，最常见）
    crop  ：居中裁剪后再缩放（原作是超宽屏、带黑边时用它）
    none  ：尺寸不同就报错
    """
    h, w = arr.shape[0], arr.shape[1]
    tw, th = target_wh
    if (w, h) == (tw, th):
        return arr, ""
    if mode == "none":
        return None, "尺寸不一致 %dx%d vs %dx%d（--fit none）" % (w, h, tw, th)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    if mode == "crop":
        # 先按短边裁成目标长宽比，再缩放
        ar_t, ar_s = tw / float(th), w / float(h)
        if ar_s > ar_t:
            nw = int(round(h * ar_t))
            img = img.crop(((w - nw) // 2, 0, (w - nw) // 2 + nw, h))
        else:
            nh = int(round(w / ar_t))
            img = img.crop((0, (h - nh) // 2, w, (h - nh) // 2 + nh))
    img = img.resize((tw, th), Image.LANCZOS)
    return np.asarray(img, dtype=np.float64), "归一化 %dx%d -> %dx%d（%s）" % (
        w, h, tw, th, "裁剪" if mode == "crop" else "缩放")


def region_de(a, b):
    """3x3 分区的 ΔE 均值：整体指标会互相抵消，分区才知道差在天空还是脚下。"""
    la = mcmp._rgb_to_lab(a)
    lb = mcmp._rgb_to_lab(b)
    d = np.sqrt(((la - lb) ** 2).sum(axis=-1))
    h, w = d.shape
    rows = []
    for r in range(3):
        for c in range(3):
            blk = d[r * h // 3:(r + 1) * h // 3, c * w // 3:(c + 1) * w // 3]
            rows.append(round(float(blk.mean()), 3))
    return rows


def worst_region(rows):
    i = max(range(len(rows)), key=lambda k: rows[k])
    return REGION_NAMES[i], rows[i]


# ---------------------------------------------------------------- 并列图
def make_pair(path_a, path_b, dst, label_a="原作", label_b="Warducks"):
    """左右并列 + 中缝 + 顶部色带：人眼扫一眼就知道差在哪。"""
    ia = Image.open(path_a).convert("RGB")
    ib = Image.open(path_b).convert("RGB")
    if ib.size != ia.size:
        ib = ib.resize(ia.size, Image.LANCZOS)
    bar = 18
    gap = 4
    w, h = ia.size
    out = Image.new("RGB", (w * 2 + gap, h + bar), (24, 24, 28))
    out.paste(ia, (0, bar))
    out.paste(ib, (w + gap, bar))
    draw = ImageDraw.Draw(out)
    draw.rectangle([0, 0, w - 1, bar - 1], fill=(150, 80, 60))
    draw.rectangle([w + gap, 0, w * 2 + gap - 1, bar - 1], fill=(60, 100, 150))
    # 顶部只写机位号与 ASCII 标记：PIL 默认位图字体画不了中文
    draw.text((4, 3), "%s  %s" % (os.path.basename(path_a)[:12], "REF"), fill=(255, 255, 255))
    draw.text((w + gap + 4, 3), "%s  %s" % (os.path.basename(path_b)[:12], "Warducks"),
              fill=(255, 255, 255))
    d = os.path.dirname(dst)
    if d and not os.path.isdir(d):
        os.makedirs(d, exist_ok=True)
    out.save(dst)
    return dst


# ---------------------------------------------------------------- 单图报告
def skip_result(level, reason, a_dir="", b_dir=""):
    """跳过也要把字段给全：main / --all 会无差别读这些键，少一个就 KeyError。

    这类分支平时走不到（有图集时永远走正常路径），所以只能用固定结构兜住。
    """
    return {
        "level": level, "verdict": "SKIP", "skip_reason": reason,
        "generated_at": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "a_dir": a_dir, "b_dir": b_dir,
        "thresholds": {"ssim_min": SSIM_MIN, "de_max": DE_MAX},
        "pairs": 0, "pass": 0, "fail": 0, "missing": [], "errors": [],
        "rows": [], "warnings": [],
    }


def report_level(level, a_dir, b_dir, out_dir, args):
    rows = []
    warns = []
    a_files = shot_files(a_dir)
    a_json = load_json(os.path.join(a_dir, "shots.json")) or {}
    a_shots = {s["index"]: s for s in a_json.get("shots", []) if "index" in s}
    if not a_files:
        return skip_result(level, "缺 Warducks 图集（先跑 map0_shots.gd，要 GPU）：%s" % a_dir,
                           a_dir=a_dir, b_dir=b_dir)
    b_files, b_meta, b_json = ref_pose_files(b_dir)
    if not b_files:
        return skip_result(level, "缺原作图集（用 --init-ref 生成骨架，等 REF.2 收录）：%s" % b_dir,
                           a_dir=a_dir, b_dir=b_dir)

    # 机位可比性：原作侧声明了 fov / focus 就拿来跟 Warducks 侧对，差太多要警告，
    # 否则「像素差很大」到底是画得不像还是站错了地方，说不清。
    b_spec = b_json.get("spec") or {}
    if b_spec.get("fov") is not None and a_json.get("spec", {}).get("fov") is not None:
        df = abs(float(b_spec["fov"]) - float(a_json["spec"]["fov"]))
        if df > FOV_TOL:
            warns.append("原作侧视场角 %.1f° 与 Warducks %.1f° 差 %.1f° > %.1f°，像素差不可全信" % (
                float(b_spec["fov"]), float(a_json["spec"]["fov"]), df, FOV_TOL))

    # 显式 --out 指向不存在的目录时也要落产物，否则「跑过了但什么都没留下」最难查
    if not os.path.isdir(out_dir):
        try:
            os.makedirs(out_dir, exist_ok=True)
        except Exception:
            pass
    pair_dir = os.path.join(out_dir, "pairs")
    if not args.no_pairs and os.path.isdir(out_dir):
        os.makedirs(pair_dir, exist_ok=True)
    a0 = mcmp.load_rgb(a_files[0])
    target = (a0.shape[1], a0.shape[0])

    indices = sorted(set(range(len(a_files))) | set(b_files))
    missing = []
    errors = []
    n_ok = 0
    n_cmp = 0
    for i in indices:
        pa = a_files[i] if i < len(a_files) else None
        pb = b_files.get(i)
        rec = {"index": i, "kind": (a_shots.get(i) or {}).get("kind", ""),
               "file_a": os.path.basename(pa) if pa else "",
               "file_b": os.path.basename(pb) if pb else ""}
        if pa is None or pb is None or not os.path.isfile(pb):
            missing.append(i)
            rec.update({"status": "missing", "ok": False})
            rows.append(rec)
            continue
        ra = mcmp.load_rgb(pa)
        rb = mcmp.load_rgb(pb)
        rb, note = fit_image(rb, target, args.fit)
        if note:
            rec["fit"] = note
        if rb is None:
            rec.update({"status": "error", "ok": False, "reason": note})
            rows.append(rec)
            errors.append(i)
            continue
        s = mcmp.ssim(ra, rb)
        de_mean, de_p95, de_max = mcmp.delta_e(ra, rb)
        regs = region_de(ra, rb)
        wname, wval = worst_region(regs)
        rec.update({
            "ssim": round(s, 6),
            "delta_e_mean": round(de_mean, 4),
            "delta_e_p95": round(de_p95, 4),
            "delta_e_max": round(de_max, 4),
            "regions": regs,
            "worst_region": wname,
            "ok": bool(s >= args.ssim_min and de_mean <= args.de_max),
            "status": "compared",
        })
        pm = b_meta.get(i) or {}
        if pm.get("focus") and a_shots.get(i, {}).get("focus"):
            fa = a_shots[i]["focus"]
            fb = pm["focus"]
            dist = sum((float(fa[k]) - float(fb[k])) ** 2 for k in range(3)) ** 0.5
            rec["focus_delta"] = round(dist, 3)
            if dist > POSE_TOL:
                rec.setdefault("warnings", []).append(
                    "机位焦点与 Warducks 差 %.1f m > %.1f m（站错地方了？）" % (dist, POSE_TOL))
        n_cmp += 1
        if rec["ok"]:
            n_ok += 1
        rows.append(rec)
        if not args.no_pairs and os.path.isdir(out_dir):
            make_pair(pb, pa, os.path.join(pair_dir, "pair_%02d.png" % i))

    if n_cmp == 0:
        if errors:
            # 有图但比对不起来（尺寸对不上等）：这是输入的错，不是关卡的错，
            # 但也不能算「跳过」——跳过会让人以为这图没问题。
            verdict = "FAIL"
            skip = "%d 个机位比对出错：%s" % (len(errors), rows[0].get("reason", ""))
        else:
            verdict = "SKIP"
            skip = "原作侧一个机位都没对上（%s）" % b_dir
    elif missing or errors:
        verdict = "PARTIAL"
        skip = "缺机位 %s%s" % (",".join("%02d" % i for i in missing[:8]),
                                "，比对出错 %s" % ",".join("%02d" % i for i in errors[:8])
                                if errors else "")
        if not args.allow_partial:
            verdict = "FAIL"
    else:
        verdict = "PASS" if n_ok == n_cmp else "FAIL"
        skip = ""
    if args.strict and warns:
        verdict = "FAIL"
    res = {
        "level": level,
        "generated_at": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "a_dir": a_dir,
        "b_dir": b_dir,
        "thresholds": {"ssim_min": args.ssim_min, "de_max": args.de_max},
        "fit": args.fit,
        "pairs": n_cmp,
        "pass": n_ok,
        "fail": n_cmp - n_ok,
        "missing": missing,
        "errors": errors,
        "verdict": verdict,
        "skip_reason": skip,
        "rows": rows,
        "warnings": warns,
    }
    if os.path.isdir(out_dir):
        write_json(os.path.join(out_dir, "atlas_cmp.json"), res)
        write_report_md(os.path.join(out_dir, "atlas_report.md"), res)
    return res


def write_report_md(path, res):
    L = []
    L.append("# M-16 视觉对拍报告：%s" % res["level"])
    L.append("")
    L.append("- 生成时间：%s（工具 `games/duckov/tools/map0_atlas_report.py`）" % res["generated_at"])
    L.append("- Warducks 侧图集：`%s`" % res.get("a_dir", ""))
    L.append("- 原作侧图集：`%s`" % res.get("b_dir", ""))
    L.append("- 判据：SSIM >= %.2f 且 ΔE(mean) <= %.1f（与 `map0_shot_cmp.py` 同一套）" % (
        res["thresholds"]["ssim_min"], res["thresholds"]["de_max"]))
    L.append("- 结论：**%s**　比到 %d 个机位，通过 %d，未过 %d，缺失 %d" % (
        res["verdict"], res["pairs"], res["pass"], res["fail"], len(res["missing"])))
    if res.get("skip_reason"):
        L.append("- 跳过原因：%s" % res["skip_reason"])
    for w in res.get("warnings", []):
        L.append("- 警告：%s" % w)
    L.append("")
    if not res["rows"]:
        L.append("（无机位可比对）")
    else:
        L.append("| 机位 | 类型 | SSIM | ΔE mean | ΔE p95 | 最差分区 | 结论 | 并列图 |")
        L.append("|---:|---|---:|---:|---:|---|---|---|")
        for r in res["rows"]:
            if r.get("status") != "compared":
                L.append("| %02d | %s | — | — | — | — | %s | — |" % (
                    r["index"], r.get("kind", ""),
                    "缺图" if r.get("status") == "missing" else "错误"))
                continue
            L.append("| %02d | %s | %.4f | %.3f | %.3f | %s %.2f | %s | ![](pairs/pair_%02d.png) |" % (
                r["index"], r.get("kind", ""), r["ssim"], r["delta_e_mean"],
                r["delta_e_p95"], r.get("worst_region", ""),
                max(r.get("regions", [0])), "**过**" if r["ok"] else "**未过**",
                r["index"]))
        L.append("")
        L.append("分区顺序：%s（3×3，从左上到右下）" % " / ".join(REGION_NAMES))
    with io.open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(L) + "\n")


# ---------------------------------------------------------------- 模板 / 收录
def init_ref(level, tag=""):
    a_dir = warducks_atlas_dir(level, tag)
    d = ref_atlas_dir(level)
    os.makedirs(d, exist_ok=True)
    a_json = load_json(os.path.join(a_dir, "shots.json")) or {}
    poses = {}
    for s in a_json.get("shots", []):
        poses[str(int(s["index"]))] = {
            "file": "",
            "kind": s.get("kind", ""),
            "u": s.get("u"), "v": s.get("v"),
            "focus": s.get("focus"),
            "note": "",
        }
    if not poses:
        poses = {str(i): {"file": "", "note": ""} for i in range(POSE_COUNT)}
    data = {
        "level": level,
        "source": "",            # 例如「原作 v1.0.6 实机录制 / 手工截图」
        "captured_by": "",
        "captured_at": "",
        "game_version": "",
        "time_of_day": "noon",
        "weather": "clear",
        "spec": {
            "fov": a_json.get("spec", {}).get("fov", 70.0),
            "size": a_json.get("spec", {}).get("size", [960, 540]),
            "pose_count": len(poses),
        },
        "poses": poses,
    }
    p = os.path.join(d, "atlas_ref.json")
    write_json(p, data)
    print("[atlas] 骨架 %s（机位 %d 个，file 留空待填）" % (p, len(poses)))
    print("[atlas] 截图按机位放进 %s，命名 shot_00.png.. 或在上面 json 里写 poses 映射" % d)
    return 0


def ingest(level, src, pattern="", mapping="", force=False):
    d = ref_atlas_dir(level)
    os.makedirs(d, exist_ok=True)
    pairs = {}
    if mapping:
        for kv in mapping.split(","):
            if "=" not in kv:
                continue
            k, v = kv.split("=", 1)
            pairs[int(k.strip())] = v.strip()
    elif pattern:
        for i in range(POSE_COUNT):
            pairs[i] = pattern % i
    else:
        # 没给映射：按文件名里的数字排序（录屏抽帧常见 f000.png / 0001.png）
        cands = sorted([f for f in os.listdir(src)
                        if f.lower().endswith((".png", ".jpg", ".jpeg"))])
        nums = []
        for f in cands:
            m = re.search(r"(\d+)", f)
            nums.append((int(m.group(1)) if m else -1, f))
        nums.sort()
        for i, (_n, f) in enumerate(nums[:POSE_COUNT]):
            pairs[i] = f
    ref_json = load_json(os.path.join(d, "atlas_ref.json")) or {"level": level, "poses": {}}
    ref_json.setdefault("poses", {})
    done = []
    for i, name in sorted(pairs.items()):
        sp = os.path.join(src, name)
        if not os.path.isfile(sp):
            print("[atlas] 机位 %02d 缺文件：%s" % (i, sp))
            continue
        dst = os.path.join(d, "shot_%02d.png" % i)
        if os.path.isfile(dst) and not force:
            print("[atlas] 机位 %02d 已存在（--force 覆盖）：%s" % (i, dst))
        else:
            shutil.copy2(sp, dst)
        e = ref_json["poses"].get(str(i)) or {}
        e["file"] = "shot_%02d.png" % i
        # --force 重收录时 original 必须跟着改：留旧的会让人以为这机位还是原来那张图
        e["original"] = name
        ref_json["poses"][str(i)] = e
        done.append(i)
    ref_json["level"] = level
    write_json(os.path.join(d, "atlas_ref.json"), ref_json)
    print("[atlas] 收录 %d/%d 个机位 -> %s" % (len(done), len(pairs), d))
    return 0 if done else 2


# ---------------------------------------------------------------- 自检
def selftest():
    n = 64
    checks = []
    black = np.zeros((n, n, 3), dtype=np.float64)
    white = np.full((n, n, 3), 255.0)
    grad = np.tile(np.linspace(0, 255, n).reshape(1, n, 1), (n, 1, 3))

    s = mcmp.ssim(grad, grad)
    checks.append(("同一张图 SSIM==1", abs(s - 1.0) < 1e-9, "%.9f" % s))
    d = mcmp.delta_e(black, black)[0]
    checks.append(("同一张图 ΔE==0", abs(d) < 1e-9, "%.9f" % d))

    # 分区：只在下半张加亮度，ΔE 的最大分区必须在下面三格
    a = np.full((90, 90, 3), 120.0)
    b = a.copy()
    b[60:, :, :] += 30
    regs = region_de(a, b)
    wi = max(range(9), key=lambda k: regs[k])
    checks.append(("下半加亮 -> 最差分区在下排", wi >= 6, "%s=%.2f" % (REGION_NAMES[wi], regs[wi])))
    checks.append(("上半未动 -> 上排 ΔE≈0", max(regs[0:3]) < 0.01, "%.4f" % max(regs[0:3])))

    # 尺寸归一化：resize / crop 都能把 2 倍尺寸压回目标，且不判错
    big = np.tile(np.linspace(0, 255, 128).reshape(1, 128, 1), (128, 1, 3))
    small = np.tile(np.linspace(0, 255, 64).reshape(1, 64, 1), (64, 1, 3))
    for mode in ("resize", "crop"):
        got, note = fit_image(big, (64, 64), mode)
        checks.append(("归一化 128->64（%s）" % mode,
                       got is not None and got.shape == (64, 64, 3), note[:40]))
    got, note = fit_image(big, (64, 64), "none")
    checks.append(("--fit none 尺寸不同 -> 报错", got is None and "不一致" in note, note[:40]))

    # 归一化后同一张渐变图应当几乎自洽（缩放带来的误差远小于阈值）
    got, _ = fit_image(big, (64, 64), "resize")
    s2 = mcmp.ssim(got, small)
    d2 = mcmp.delta_e(got, small)[0]
    checks.append(("缩放后渐变图 SSIM>0.95", s2 > 0.95, "%.4f" % s2))
    checks.append(("缩放后渐变图 ΔE<3", d2 < 3.0, "%.3f" % d2))

    # 阈值行为：整张 +20 亮度必须判未过；+3 判过
    base = np.full((64, 64, 3), 120.0)
    s20 = mcmp.ssim(base, base + 20)
    d20 = mcmp.delta_e(base, base + 20)[0]
    d3 = mcmp.delta_e(base, base + 3)[0]
    checks.append(("+20 亮度 ΔE>5（判未过）", d20 > 5.0, "%.3f" % d20))
    checks.append(("+3 亮度 ΔE<5（判过）", d3 < 5.0, "%.3f" % d3))
    checks.append(("纯色 +20 的 SSIM 盲区（靠 ΔE 兜底）", s20 > 0.9, "%.4f" % s20))

    # 判定行为：端到端跑一遍 report_level。CI 里门禁只跑 --all，判定分支本身
    # 也得有回归，否则「该红没红」这种错最安静。
    import argparse as _ap
    import tempfile as _tf
    tmp = _tf.mkdtemp(prefix="map0_atlas_selftest_")
    try:
        adir = os.path.join(tmp, "a")
        bsame = os.path.join(tmp, "b_same")
        bsmall = os.path.join(tmp, "b_small")
        bgap = os.path.join(tmp, "b_gap")
        bstruct = os.path.join(tmp, "b_struct")
        for d in (adir, bsame, bsmall, bgap, bstruct):
            os.makedirs(d)
        tile = np.tile(np.linspace(0, 255, 32).reshape(1, 32, 1), (32, 1, 3))
        tile8 = tile.astype(np.uint8)
        for i in range(3):
            Image.fromarray(tile8).save(os.path.join(adir, "shot_%02d.png" % i))
            Image.fromarray(tile8).save(os.path.join(bsame, "shot_%02d.png" % i))
            Image.fromarray(tile8).resize((16, 16)).save(
                os.path.join(bsmall, "shot_%02d.png" % i))
            if i != 1:
                shutil.copy(os.path.join(adir, "shot_%02d.png" % i),
                            os.path.join(bgap, "shot_%02d.png" % i))
            # 结构错位：整体亮度不变，只在中间挖掉一块（几何不在原位）。
            # 这条是防「只看亮度」的盲区：换了一张图但色调一致时也必须判红。
            st = tile8.copy()
            st[8:24, 8:24] = 0
            Image.fromarray(st).save(os.path.join(bstruct, "shot_%02d.png" % i))

        def _ns(**kw):
            d = dict(ssim_min=SSIM_MIN, de_max=DE_MAX, fit="resize", no_pairs=True,
                     allow_partial=False, strict=False, quiet=True)
            d.update(kw)
            return _ap.Namespace(**d)

        r = report_level("t", adir, bsame, os.path.join(tmp, "o1"), _ns())
        checks.append(("两侧全同 -> PASS", r["verdict"] == "PASS", r["verdict"]))
        r = report_level("t", adir, bgap, os.path.join(tmp, "o2"), _ns())
        checks.append(("机位不齐 -> FAIL", r["verdict"] == "FAIL", r["verdict"]))
        r = report_level("t", adir, bgap, os.path.join(tmp, "o3"), _ns(allow_partial=True))
        checks.append(("--allow-partial -> PARTIAL", r["verdict"] == "PARTIAL", r["verdict"]))
        r = report_level("t", adir, bsmall, os.path.join(tmp, "o4"), _ns(fit="none"))
        checks.append(("--fit none 尺寸不符 -> FAIL 不 SKIP",
                       r["verdict"] == "FAIL", r["verdict"]))
        r = report_level("t", adir, os.path.join(tmp, "nope"), os.path.join(tmp, "o5"), _ns())
        keys = ("pairs", "pass", "fail", "missing", "errors", "rows", "warnings")
        checks.append(("缺原作侧 -> SKIP 且字段齐全",
                       r["verdict"] == "SKIP" and all(k in r for k in keys), r["verdict"]))
        r = report_level("t", os.path.join(tmp, "nope"), bsame, os.path.join(tmp, "o6"), _ns())
        checks.append(("缺 Warducks 侧 -> SKIP 且字段齐全",
                       r["verdict"] == "SKIP" and all(k in r for k in keys), r["verdict"]))
        r = report_level("t", adir, bstruct, os.path.join(tmp, "o7"), _ns())
        checks.append(("结构错位（挖块）-> FAIL", r["verdict"] == "FAIL",
                       "%s 未过=%d" % (r["verdict"], r["fail"])))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    ok = True
    for name, passed, got_s in checks:
        print("[selftest] %-38s %s (%s)" % (name, "PASS" if passed else "FAIL", got_s))
        ok = ok and passed
    SELFTEST["total"] = len(checks)
    SELFTEST["pass"] = sum(1 for c in checks if c[1])
    print("[selftest] 断言=%d 通过=%d -> %s" % (
        len(checks), sum(1 for c in checks if c[1]), "PASS" if ok else "FAIL"))
    return 0 if ok else 1


def run_all(args):
    """--all 的那一遍：每套存在的图集都比一次，缺一侧就跳过。"""
    ids = levels_with_atlas()
    if not ids:
        print("[atlas] 图=0 通过=0 未过=0 跳过=[没有图集]")
        return selftest()
    res_list = []
    for lid in ids:
        a_dir = warducks_atlas_dir(lid, args.tag)
        b_dir = args.b if (args.b and len(ids) == 1) else ref_atlas_dir(lid)
        res_list.append(report_level(lid, a_dir, b_dir, a_dir, args))
    n_pass = sum(1 for r in res_list if r["verdict"] in ("PASS", "PARTIAL"))
    n_fail = sum(1 for r in res_list if r["verdict"] == "FAIL")
    skip = ["%s(%s)" % (r["level"], r.get("skip_reason", "")[:28])
            for r in res_list if r["verdict"] == "SKIP"]
    for r in res_list:
        if not args.quiet:
            print("[atlas] %-10s %-7s 机位=%d 通过=%d 未过=%d 缺失=%d" % (
                r["level"], r["verdict"], r["pairs"], r["pass"], r["fail"],
                len(r["missing"])))
    print("[atlas] 图=%d 通过=%d 未过=%d 跳过=[%s]" % (
        len(res_list), n_pass, n_fail, ", ".join(skip) if skip else "无"))
    return 1 if n_fail else 0


def pose_check(level):
    """机位契约：Warducks 落出来那 20 个机位，必须跟 docs/ref/capture/atlas/<id>/
    atlas_ref.json 里登记的期望对得上（类型 / uv / 焦点 / fov，焦点差 ≤ POSE_TOL 米）。

    为什么单独查这一条：原作侧还没收进来之前没法对拍，但机位一旦漂了（改了相机
    高度、换了机位表、换了 FOV），等原作真收进来那天比出来的是「站错了地方」而不是
    「画得不像」——那时候再查，之前出的图集全废。这条不依赖任何外部图，随时能跑。
    """
    ref = load_json(os.path.join(ref_atlas_dir(level), "atlas_ref.json"))
    sj = load_json(os.path.join(warducks_atlas_dir(level), "shots.json"))
    out = {"level": level, "status": "skip", "n": 0, "bad": [], "reason": ""}
    if not sj:
        out["reason"] = "无 Warducks 图集"
        return out
    if not ref:
        out["reason"] = "无机位登记（先跑 --init-ref）"
        return out
    shots = sj.get("shots") or []
    poses = ref.get("poses") or {}
    out["n"] = len(shots)
    want_n = int((ref.get("spec") or {}).get("pose_count", POSE_COUNT) or POSE_COUNT)
    if len(shots) != want_n:
        out["bad"].append("机位数 %d ≠ 登记 %d" % (len(shots), want_n))
    fov_a = float((sj.get("spec") or {}).get("fov", 0.0))
    fov_b = float((ref.get("spec") or {}).get("fov", 0.0))
    if fov_b > 0.0 and abs(fov_a - fov_b) > FOV_TOL:
        out["bad"].append("fov %.1f ≠ 登记 %.1f" % (fov_a, fov_b))
    for s in shots:
        idx = int(s.get("index", 0))
        p = poses.get(str(idx))
        if not p:
            continue
        if str(p.get("kind", "")) != str(s.get("kind", "")):
            out["bad"].append("%02d 类型 %s ≠ 登记 %s" % (
                idx, s.get("kind"), p.get("kind")))
        u = float(p.get("u", -1.0))
        if u >= 0.0 and abs(u - float(s.get("u", -1.0))) > 1e-6:
            out["bad"].append("%02d u %.2f ≠ 登记 %.2f" % (
                idx, float(s.get("u", 0.0)), u))
        v = float(p.get("v", -1.0))
        if v >= 0.0 and abs(v - float(s.get("v", -1.0))) > 1e-6:
            out["bad"].append("%02d v %.2f ≠ 登记 %.2f" % (
                idx, float(s.get("v", 0.0)), v))
        fa = p.get("focus") or []
        fb = s.get("focus") or []
        if len(fa) == 3 and len(fb) == 3:
            d = sum((float(fa[k]) - float(fb[k])) ** 2 for k in range(3)) ** 0.5
            if d > POSE_TOL:
                out["bad"].append("%02d 焦点差 %.2f m（容差 %.1f）" % (idx, d, POSE_TOL))
    out["status"] = "bad" if out["bad"] else "ok"
    return out


def run_pose_all(args):
    """所有图集的机位契约一遍过，返回 (通过数, 未过数)。"""
    ids = levels_with_atlas()
    n_ok = 0
    n_bad = 0
    skip = []
    for lid in ids:
        r = pose_check(lid)
        if r["status"] == "ok":
            n_ok += 1
            if not args.quiet:
                print("[pose] %-10s 机位=%d 契约=OK" % (lid, r["n"]))
        elif r["status"] == "bad":
            n_bad += 1
            print("[pose] %-10s 机位=%d 契约=不符：%s" % (
                lid, r["n"], "; ".join(r["bad"][:4])))
        else:
            skip.append("%s(%s)" % (lid, r["reason"]))
    print("[pose] 图=%d 通过=%d 未过=%d 跳过=[%s]" % (
        len(ids), n_ok, n_bad, ", ".join(skip) if skip else "无"))
    return n_ok, n_bad



def run_ci(args):
    """CI 用的那一遍：度量自检 + 全量对拍，两件都要。

    只跑对拍的话，原作侧没收进来之前是 5/5 跳过，门禁等于空转；度量与判定本身
    （SSIM / ΔE / 分区 / 尺寸归一化 / 该红有没有红）不依赖任何外部图，永远跑得了。
    所以 CI 模式下两段都跑，任一段失败就红。
    """
    rc_self = selftest()
    n_ok, n_bad = run_pose_all(args)
    rc_all = run_all(args)
    ok = rc_self == 0 and n_bad == 0 and rc_all == 0
    print("[atlas] 图=全部 自检=%d/%d 机位=%d/%d 对拍=%s -> %s" % (
        SELFTEST["pass"], SELFTEST["total"], n_ok, n_ok + n_bad,
        "PASS" if rc_all == 0 else "FAIL", "PASS" if ok else "FAIL"))
    return 0 if ok else 1


# ---------------------------------------------------------------- 入口
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--level", default="")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--a", default="", help="Warducks 侧图集目录（默认 tools/_out/level/<id>/shots）")
    ap.add_argument("--b", default="", help="原作侧图集目录（默认 docs/ref/capture/atlas/<id>）")
    ap.add_argument("--out", default="", help="报告输出目录（默认跟 Warducks 图集同目录）")
    ap.add_argument("--tag", default="", help="Warducks 图集后缀，对应 map0_shots.gd 的 --tag")
    ap.add_argument("--fit", default="resize", choices=["resize", "crop", "none"])
    ap.add_argument("--ssim-min", type=float, default=SSIM_MIN)
    ap.add_argument("--de-max", type=float, default=DE_MAX)
    ap.add_argument("--allow-partial", action="store_true")
    ap.add_argument("--strict", action="store_true")
    ap.add_argument("--no-pairs", action="store_true")
    ap.add_argument("--quiet", action="store_true")
    ap.add_argument("--init-ref", action="store_true")
    ap.add_argument("--ingest", action="store_true")
    ap.add_argument("--src", default="")
    ap.add_argument("--pattern", default="")
    ap.add_argument("--map", default="")
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--ci", action="store_true",
                    help="CI 模式：先跑度量自检，再跑全量对拍，任一段失败即红")
    args = ap.parse_args()

    if args.selftest:
        return selftest()
    if args.ci:
        return run_ci(args)
    if args.init_ref:
        if not args.level:
            print("[atlas] --init-ref 需要 --level <id>")
            return 2
        return init_ref(args.level, args.tag)
    if args.ingest:
        if not args.level or not args.src:
            print("[atlas] --ingest 需要 --level <id> 与 --src <dir>")
            return 2
        return ingest(args.level, args.src, args.pattern, args.map, args.force)

    if args.all:
        return run_all(args)

    if not args.level and not (args.a and args.b):
        print("[atlas] 需要 --level <id> 或 --a/--b，或 --all")
        return 2
    level = args.level or "pair"
    a_dir = args.a or warducks_atlas_dir(level, args.tag)
    b_dir = args.b or ref_atlas_dir(level)
    out_dir = args.out or a_dir
    res = report_level(level, a_dir, b_dir, out_dir, args)
    if not args.quiet:
        for r in res["rows"]:
            if r.get("status") == "compared":
                print("[atlas] %02d %-7s SSIM=%.4f ΔE=%.3f (p95 %.3f) 最差=%s %.2f %s" % (
                    r["index"], r.get("kind", ""), r["ssim"], r["delta_e_mean"],
                    r["delta_e_p95"], r.get("worst_region", ""),
                    max(r.get("regions", [0])), "PASS" if r["ok"] else "FAIL"))
            else:
                print("[atlas] %02d %-7s %s" % (
                    r["index"], r.get("kind", ""),
                    "缺原作侧图" if r.get("status") == "missing" else r.get("reason", "")))
        for w in res["warnings"]:
            print("[atlas] 警告：%s" % w)
    print("[atlas] 图=%s 机位=%d 通过=%d 未过=%d 缺失=%d -> %s%s" % (
        res["level"], res["pairs"], res["pass"], res["fail"], len(res["missing"]),
        res["verdict"],
        ("（%s）" % res["skip_reason"]) if res.get("skip_reason") else ""))
    if res["verdict"] in ("PASS", "PARTIAL", "SKIP"):
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
