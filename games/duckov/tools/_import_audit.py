# -*- coding: utf-8 -*-
"""MAP.0 / M-12 —— 资源导入预设审计（+ 批量修正）。

一张新关卡要往工程里塞几百张贴图 / 上千个 obj，`.import` 是引擎侧的"事实"：
压不压缩、开不开 mipmap、法线贴图按不按法线导，全写在这里。散着不管的结果
是——同一批贴图，谁先被谁碰过一次就长一个样，换台机器重导又变一个样。

本脚本把预设钉成一张表，扫全工程的 `.import`，分成两档报：
   * 规范内（红）：关卡量产链路自己的资产，见 SCOPE_DIRS。这些不合规就是
     我们的 Bug，直接判失败；
   * 提示（不判失败）：角色 / 武器 / UI 等历史资产。它们有很多"名字不像法线
     但确实是法线"（Butcher-bone_1.png）这类历史事实，脚本只列出来，不改。

用法：
   python games/duckov/tools/_import_audit.py            # 只审计
   python games/duckov/tools/_import_audit.py --fix      # 顺手把规范内的改对
报告：tools/_out/import/import_audit.csv
"""
import argparse
import io
import os
import re
import sys

## 本脚本在 games/duckov/tools/ 下，工程根是往上四级
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.dirname(os.path.abspath(__file__)))))
## 关卡量产链路自己的资产目录（相对工程根）
SCOPE_DIRS = (
    "games/duckov/art/level/textures",
    "games/duckov/art/level/meshes",
)
REPORT = os.path.join(ROOT, "tools", "_out", "import", "import_audit.csv")
SKIP_DIRS = {".git", ".godot", "_out"}
NOTE_LIMIT = 12

## 贴图预设：VRAM 压缩（S3TC）+ mipmap。3D 场景贴图一律走这套
PRESET_TEX = {
    "compress/mode": "2",
    "mipmaps/generate": "true",
    "detect_3d/compress_to": "0",
}
## obj 预设：切线必须生成（没切线法线贴图就是糊的）、不关压缩、不缩放
PRESET_OBJ = {
    "generate_tangents": "true",
    "force_disable_mesh_compression": "false",
    "scale_mesh": "Vector3(1, 1, 1)",
    "offset_mesh": "Vector3(0, 0, 0)",
}
## 法线贴图命名判定：与 level_material_spec.gd / _level_mat_build.py 保持一致
NORMAL_NAME = re.compile(r"(?i)(_nm|_nrm|_n|normal)(?:[ _]?\d+)?$")
IMAGE_EXT = re.compile(r"\.(png|jpg|jpeg|tga|webp|bmp|exr|hdr|svg)$", re.I)


def looks_like_normal(path):
    stem = IMAGE_EXT.sub("", os.path.basename(path))
    return NORMAL_NAME.search(stem.split(" @")[0]) is not None


def read_fields(path):
    """`.import` 是 ini：[remap] / [deps] / [params] 三段，值一律 key=value。
    metadata 是多行 JSON（行首是引号或大括号），跳过。"""
    raw = io.open(path, "rb").read()
    text = raw.decode("utf-8", "replace")
    fields = {}
    for line in text.splitlines():
        if "=" not in line or line[:1] in (" ", "\t", '"', "}"):
            continue
        k, v = line.split("=", 1)
        fields[k.strip()] = v.strip()
    return fields, ("\r\n" in raw.decode("utf-8", "replace")), text


def in_scope(rel):
    rel = rel.replace("\\", "/")
    return any(rel.startswith(d + "/") for d in SCOPE_DIRS)


def scan():
    files = []
    for dp, dn, fn in os.walk(ROOT):
        dn[:] = [d for d in dn if d not in SKIP_DIRS]
        for f in fn:
            if f.endswith(".import"):
                files.append(os.path.join(dp, f))
    files.sort()
    return files


def check(path, fix=False):
    """返回 (问题列表, 是否已修)。问题串里带 scope 前缀由调用方加。"""
    fields, crlf, text = read_fields(path)
    rel = os.path.relpath(path, ROOT).replace("\\", "/")
    issues = []
    src = fields.get("source_file", "").strip('"')
    src_abs = src.replace("res://", "")

    if "uid" not in fields:
        # 没有 uid 的 .import，引擎会在首次导入时补；但补之前任何按 uid 的
        # 引用都挂不上，量产时要能一眼看见
        issues.append("缺 uid")
    if crlf:
        issues.append("CRLF 行尾")
    if src_abs and not os.path.exists(os.path.join(ROOT, src_abs)):
        issues.append("源文件缺失：%s" % src_abs)

    typ = fields.get("type", "").strip('"')
    changed = False
    if typ == "CompressedTexture2D":
        for k, want in PRESET_TEX.items():
            got = fields.get(k)
            if got != want:
                issues.append("%s=%s（应为 %s）" % (k, got, want))
                text = _set(text, k, want)
                changed = True
        want_nm = looks_like_normal(src_abs)
        got_nm = fields.get("compress/normal_map") == "1"
        if got_nm != want_nm:
            issues.append("normal_map=%d（按命名应为 %d）" % (int(got_nm), int(want_nm)))
            text = _set(text, "compress/normal_map", "1" if want_nm else "0")
            changed = True
        # 法线贴图不能补 alpha 边：补了边缘一圈会亮
        want_fix = "false" if want_nm else "true"
        if fields.get("process/fix_alpha_border") != want_fix:
            issues.append("fix_alpha_border=%s（法线图=%s 时应为 %s）" % (
                fields.get("process/fix_alpha_border"), want_nm, want_fix))
            text = _set(text, "process/fix_alpha_border", want_fix)
            changed = True
    elif fields.get("importer", "").strip('"') == "wavefront_obj":
        for k, want in PRESET_OBJ.items():
            got = fields.get(k)
            if got != want:
                issues.append("%s=%s（应为 %s）" % (k, got, want))
    if changed and fix:
        io.open(path, "w", encoding="utf-8", newline="\n").write(text)
    return issues, changed


def _set(text, key, value):
    pat = re.compile(r"(?m)^%s=.*$" % re.escape(key))
    if pat.search(text):
        return pat.sub("%s=%s" % (key, value), text, count=1)
    # 没有这一行就补到 [params] 段末尾
    return text.rstrip("\n") + "\n%s=%s\n" % (key, value)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--fix", action="store_true", help="把规范内不合规的 .import 直接改对")
    args = ap.parse_args()

    files = scan()
    n_tex = 0
    n_mesh = 0
    scoped = 0
    violations = []
    hints = []
    fixed = 0
    for p in files:
        rel = os.path.relpath(p, ROOT).replace("\\", "/")
        ## 只修规范内。历史资产（提示档）只报不改：它们有"名字不像法线但确实
        ## 是法线"这类事实，拿命名去改会把人家的法线图改成普通图
        fix_this = args.fix and in_scope(rel)
        issues, changed = check(p, fix=fix_this)
        if changed and fix_this:
            fixed += 1
        fields, _, _ = read_fields(p)
        typ = fields.get("type", "").strip('"')
        if typ == "CompressedTexture2D":
            n_tex += 1
        elif fields.get("importer", "").strip('"') == "wavefront_obj":
            n_mesh += 1
        if in_scope(rel):
            scoped += 1
            for it in issues:
                violations.append((rel, it))
        else:
            for it in issues:
                hints.append((rel, it))

    _write_report(violations, hints)
    for rel, it in violations[:NOTE_LIMIT]:
        print("  [违规] %s : %s" % (rel, it))
    if len(violations) > NOTE_LIMIT:
        print("  [违规] …… 另有 %d 条见报告" % (len(violations) - NOTE_LIMIT))
    for rel, it in hints[:NOTE_LIMIT]:
        print("  [提示] %s : %s" % (rel, it))
    if len(hints) > NOTE_LIMIT:
        print("  [提示] …… 另有 %d 条见报告" % (len(hints) - NOTE_LIMIT))
    print("[import] 文件=%d 纹理=%d 网格=%d 规范内=%d 违规=%d 提示=%d%s" % (
        len(files), n_tex, n_mesh, scoped, len(violations), len(hints),
        " 已修=%d" % fixed if args.fix else ""))
    return 1 if violations else 0


def _write_report(violations, hints):
    d = os.path.dirname(REPORT)
    if not os.path.isdir(d):
        os.makedirs(d)
    lines = ["path,level,issue"]
    for rel, it in violations:
        lines.append('"%s",违规,"%s"' % (rel, it.replace('"', "'")))
    for rel, it in hints:
        lines.append('"%s",提示,"%s"' % (rel, it.replace('"', "'")))
    io.open(REPORT, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")


if __name__ == "__main__":
    sys.exit(main())
