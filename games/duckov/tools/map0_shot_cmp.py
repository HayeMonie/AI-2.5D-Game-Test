#!/usr/bin/env python3
"""MAP.0 / M-16 —— 图集对拍：两张图集的逐机位 SSIM / ΔE 报告。

只依赖 numpy + PIL（仓里没有 scipy，SSIM 与色彩空间转换都手写）。

用法：
  # 图集对图集（逐机位，同 index 相比）
  python map0_shot_cmp.py --a <dirA> --b <dirB> [--out shot_cmp.json]

  # 单张对单张（做负向测试很方便：拿 00 比 12）
  python map0_shot_cmp.py --a-file a.png --b-file b.png

  # 把 B 侧整体提亮再比（验证 ΔE/SSIM 会动）
  python map0_shot_cmp.py --a <dirA> --b <dirA> --brighten 10

判据照抄待做清单：SSIM >= 0.90 且 ΔE(mean) <= 5.0。
退出码：0 全过；1 有未达标的机位；2 输入/参数不对。
"""

import argparse
import io
import json
import os
import sys

import numpy as np
from PIL import Image

SSIM_MIN = 0.90
DE_MAX = 5.0
WIN = 11
SIGMA = 1.5
K1 = 0.01
K2 = 0.03
L = 255.0


def _gauss1d(win=WIN, sigma=SIGMA):
    r = np.arange(win, dtype=np.float64) - (win - 1) / 2.0
    w = np.exp(-(r * r) / (2.0 * sigma * sigma))
    return w / w.sum()


def _blur2d(img, w):
    """可分离高斯模糊，边缘按 0 填充。"""
    half = len(w) // 2
    tmp = np.zeros_like(img)
    pad = np.zeros((img.shape[0] + 2 * half, img.shape[1]), dtype=np.float64)
    pad[half:half + img.shape[0], :] = img
    for k, wk in enumerate(w):
        tmp += wk * pad[k:k + img.shape[0], :]
    out = np.zeros_like(img)
    pad2 = np.zeros((img.shape[0], img.shape[1] + 2 * half), dtype=np.float64)
    pad2[:, half:half + img.shape[1]] = tmp
    for k, wk in enumerate(w):
        out += wk * pad2[:, k:k + img.shape[1]]
    return out


def _luminance(rgb):
    # Rec.709
    return rgb[..., 0] * 0.2126 + rgb[..., 1] * 0.7152 + rgb[..., 2] * 0.0722


def ssim(a, b):
    """手写 SSIM：11x11 高斯滑窗，取有效区均值。a/b 为同尺寸 RGB float 数组。"""
    if a.shape != b.shape:
        return None
    x = _luminance(a)
    y = _luminance(b)
    w = _gauss1d()
    c1 = (K1 * L) ** 2
    c2 = (K2 * L) ** 2
    ux = _blur2d(x, w)
    uy = _blur2d(y, w)
    uxx = _blur2d(x * x, w)
    uyy = _blur2d(y * y, w)
    uxy = _blur2d(x * y, w)
    vx = uxx - ux * ux
    vy = uyy - uy * uy
    vxy = uxy - ux * uy
    vx = np.maximum(vx, 0.0)
    vy = np.maximum(vy, 0.0)
    num = (2.0 * ux * uy + c1) * (2.0 * vxy + c2)
    den = (ux * ux + uy * uy + c1) * (vx + vy + c2)
    m = num / den
    half = WIN // 2
    core = m[half:m.shape[0] - half, half:m.shape[1] - half]
    return float(core.mean())


def _srgb_to_linear(c):
    c = c.astype(np.float64)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _rgb_to_lab(rgb):
    lin = _srgb_to_linear(rgb / 255.0)
    m = np.array([
        [0.4124564, 0.3575761, 0.1804375],
        [0.2126729, 0.7151522, 0.0721750],
        [0.0193339, 0.1191920, 0.9503041],
    ], dtype=np.float64)
    xyz = lin @ m.T
    wp = np.array([0.95047, 1.00000, 1.08883], dtype=np.float64)
    t = xyz / wp
    eps = 0.008856
    f = np.where(t > eps, np.cbrt(t), 7.787 * t + 16.0 / 116.0)
    lab = np.empty_like(f)
    lab[..., 0] = 116.0 * f[..., 1] - 16.0
    lab[..., 1] = 500.0 * (f[..., 0] - f[..., 1])
    lab[..., 2] = 200.0 * (f[..., 1] - f[..., 2])
    return lab


def delta_e(a, b):
    """CIE76 ΔE，返回 (mean, p95, max)。"""
    if a.shape != b.shape:
        return (None, None, None)
    la = _rgb_to_lab(a)
    lb = _rgb_to_lab(b)
    d = np.sqrt(((la - lb) ** 2).sum(axis=-1))
    return (float(d.mean()), float(np.percentile(d, 95)), float(d.max()))


def load_rgb(path):
    im = Image.open(path)
    if im.mode != "RGB":
        im = im.convert("RGB")
    return np.asarray(im, dtype=np.float64)


def compare_images(a, b, a_tag="", b_tag=""):
    rec = {"a": a_tag, "b": b_tag}
    if a.shape != b.shape:
        rec.update({"ok": False, "reason": "尺寸不一致 %s vs %s" % (a.shape, b.shape)})
        return rec
    s = ssim(a, b)
    de_mean, de_p95, de_max = delta_e(a, b)
    rec.update({
        "size": [int(a.shape[1]), int(a.shape[0])],
        "ssim": round(s, 6),
        "delta_e_mean": round(de_mean, 4),
        "delta_e_p95": round(de_p95, 4),
        "delta_e_max": round(de_max, 4),
        "ok": bool(s >= SSIM_MIN and de_mean <= DE_MAX),
    })
    return rec


def _shots_of(d):
    j = os.path.join(d, "shots.json")
    if os.path.isfile(j):
        with io.open(j, encoding="utf-8") as f:
            return json.load(f), j
    return None, None


def shot_files(d):
    out = []
    for i in range(1000):
        p = os.path.join(d, "shot_%02d.png" % i)
        if not os.path.isfile(p):
            break
        out.append(p)
    return out


def selftest():
    """用构造出来的图校验 SSIM / ΔE 本身没写错。"""
    n = 64
    black = np.zeros((n, n, 3), dtype=np.float64)
    white = np.full((n, n, 3), 255.0)
    gray = np.full((n, n, 3), 128.0)
    gray10 = gray + 10.0
    checks = []

    s, (d, _, _) = ssim(black, black), delta_e(black, black)
    checks.append(("同一张图 SSIM==1", abs(s - 1.0) < 1e-9, "%.9f" % s))
    checks.append(("同一张图 ΔE==0", abs(d) < 1e-9, "%.9f" % d))

    d2 = delta_e(black, white)[0]
    checks.append(("纯黑 vs 纯白 ΔE≈100", abs(d2 - 100.0) < 0.5, "%.3f" % d2))

    s3 = ssim(black, white)
    checks.append(("纯黑 vs 纯白 SSIM≈0", s3 is not None and s3 < 0.05, "%.4f" % s3))

    d4 = delta_e(gray, gray10)[0]
    checks.append(("灰 128→138 ΔE∈(3,5)", 3.0 < d4 < 5.0, "%.3f" % d4))

    s5 = ssim(gray, gray10)
    checks.append(("纯色块 SSIM 对亮度不敏感（阈值盲区）", s5 > 0.99, "%.4f" % s5))

    checks.append(("尺寸不一致返回 None", ssim(black, np.zeros((8, 8, 3))) is None, "None"))

    ok = True
    for name, passed, got in checks:
        print("[selftest] %-34s %s (%s)" % (name, "PASS" if passed else "FAIL", got))
        ok = ok and passed
    print("[selftest] -> %s" % ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


def main():
    global SSIM_MIN, DE_MAX
    if "--selftest" in sys.argv:
        return selftest()
    ap = argparse.ArgumentParser()
    ap.add_argument("--a", default="")
    ap.add_argument("--b", default="")
    ap.add_argument("--a-file", default="")
    ap.add_argument("--b-file", default="")
    ap.add_argument("--out", default="")
    ap.add_argument("--ssim-min", type=float, default=SSIM_MIN)
    ap.add_argument("--de-max", type=float, default=DE_MAX)
    ap.add_argument("--brighten", type=float, default=0.0,
                    help="把 B 侧每个通道加上这个值再比（负向测试用）")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    SSIM_MIN = args.ssim_min
    DE_MAX = args.de_max

    pairs = []
    if args.a_file and args.b_file:
        pairs.append((args.a_file, args.b_file, os.path.basename(args.a_file),
                      os.path.basename(args.b_file)))
    elif args.a and args.b:
        fa, fb = shot_files(args.a), shot_files(args.b)
        if not fa:
            print("[cmp] A 侧没有 shot_XX.png：%s" % args.a)
            return 2
        if len(fa) != len(fb):
            print("[cmp] 两侧机位数不同：%d vs %d" % (len(fa), len(fb)))
            return 2
        ja, _ = _shots_of(args.a)
        jb, _ = _shots_of(args.b)
        for pa, pb in zip(fa, fb):
            ta = os.path.basename(pa)
            tb = os.path.basename(pb)
            pairs.append((pa, pb, ta, tb))
        if ja and jb:
            sa = {s["index"]: s for s in ja.get("shots", [])}
            sb = {s["index"]: s for s in jb.get("shots", [])}
            for i in sorted(set(sa) & set(sb)):
                if sa[i]["position"] != sb[i]["position"] or \
                        sa[i]["target"] != sb[i]["target"]:
                    print("[cmp] 警告：机位 %02d 两侧相机不一致 A=%s/%s B=%s/%s" % (
                        i, sa[i]["position"], sa[i]["target"],
                        sb[i]["position"], sb[i]["target"]))
    else:
        print("[cmp] 需要 --a/--b 或 --a-file/--b-file")
        return 2

    rows = []
    for pa, pb, ta, tb in pairs:
        a = load_rgb(pa)
        b = load_rgb(pb)
        if args.brighten:
            b = np.clip(b + args.brighten, 0.0, 255.0)
        rec = compare_images(a, b, ta, tb)
        rec["index"] = len(rows)
        rows.append(rec)
        if not args.quiet:
            if rec.get("ssim") is None:
                print("[cmp] %-12s vs %-12s %s" % (ta, tb, rec.get("reason")))
            else:
                print("[cmp] %-12s vs %-12s SSIM=%.4f ΔE=%.3f (p95 %.3f) %s" % (
                    ta, tb, rec["ssim"], rec["delta_e_mean"], rec["delta_e_p95"],
                    "PASS" if rec["ok"] else "FAIL"))

    n_ok = sum(1 for r in rows if r.get("ok"))
    n = len(rows)
    summary = {
        "a": args.a or args.a_file,
        "b": args.b or args.b_file,
        "brighten": args.brighten,
        "thresholds": {"ssim_min": args.ssim_min, "de_max": args.de_max},
        "pairs": n,
        "pass": n_ok,
        "fail": n - n_ok,
        "verdict": "PASS" if n_ok == n and n > 0 else "FAIL",
    }
    out = {"summary": summary, "rows": rows}
    dst = args.out
    if not dst and args.a:
        dst = os.path.join(args.a, "shot_cmp.json")
    if dst:
        d = os.path.dirname(dst)
        if d and not os.path.isdir(d):
            os.makedirs(d, exist_ok=True)
        with io.open(dst, "w", encoding="utf-8", newline="\n") as f:
            f.write(json.dumps(out, ensure_ascii=False, indent="\t"))
        print("[cmp] 报告 %s" % dst)
    print("[cmp] 机位=%d 通过=%d 未过=%d -> %s" % (n, n_ok, n - n_ok, summary["verdict"]))
    return 0 if summary["verdict"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
