"""把 Unity 角色材质用的 MMOR(R=金属度, A=光滑度) 图烘焙成 Godot 可用的
金属度 / 粗糙度 灰度图，并补齐 .import。

SH_StandardPBR 的 Separate 模式只读 metallic_tex.r / roughness_tex.r，
所以烘焙成灰度 RGB 图即可。粗糙度 = 1 - (光滑度 * 材质上的 _Smoothness)。

用法:
  python tools/_char_mat_build.py
"""
import hashlib
import math
import os

from PIL import Image, ImageStat
import numpy as np

SRC = r"D:\GodotProject\GodotAssetPreview\duckov\textures"
DST = r"D:\GodotProject\warducks\games\duckov\art\character"
RES = "res://games/duckov/art/character/%s.png"

# (源 MMOR 文件名, 输出前缀, Unity _Smoothness)
JOBS = [
    ("T_Clothes_LV4_M @3344.png", "T_Clothes_LV4", 1.0),
    ("T_Helmets_LV3_M @1205.png", "T_Helmets_LV3", 0.7),
]

# 需要(重)写 .import 的贴图: (文件名, 是否法线)
IMPORTS = [
    ("T_Clothes_LV4_N.png", True),
    ("T_Clothes_LV4_Metallic.png", False),
    ("T_Clothes_LV4_Roughness.png", False),
    ("T_Helmets_LV3_Metallic.png", False),
    ("T_Helmets_LV3_Roughness.png", False),
]


def md5_res(name: str) -> str:
    return hashlib.md5((RES % name.removesuffix(".png")).encode("utf-8")).hexdigest()


def write_import(name: str, normal: bool) -> None:
    h = md5_res(name)
    normal_map = 1 if normal else 0
    inv = "true" if normal else "false"
    fix = "false" if normal else "false"
    body = f"""[remap]

importer="texture"
type="CompressedTexture2D"
path.s3tc="res://.godot/imported/{name}-{h}.s3tc.ctex"
metadata={{
"imported_formats": ["s3tc_bptc"],
"vram_texture": true
}}

[deps]

source_file="{RES % name.removesuffix('.png')}"
dest_files=["res://.godot/imported/{name}-{h}.s3tc.ctex"]

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/uastc_level=0
compress/rdo_quality_loss=0.0
compress/hdr_compression=1
compress/normal_map={normal_map}
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/channel_remap/red=0
process/channel_remap/green=1
process/channel_remap/blue=2
process/channel_remap/alpha=3
process/fix_alpha_border={fix}
process/premult_alpha=false
process/normal_map_invert_y={inv}
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=0
"""
    with open(os.path.join(DST, name + ".import"), "w", encoding="utf-8", newline="\n") as f:
        f.write(body)


def gray(arr) -> Image.Image:
    a = np.clip(arr, 0, 255).astype(np.uint8)
    return Image.fromarray(np.repeat(a[:, :, None], 3, axis=2), "RGB")


def copy_normal_safe(name: str) -> bool:
    """从源目录复制角色法线；坏通道(A,Y,Y,X)则重建 RGB。返回是否重建。

    与 _level_mat_build.py 的 copy_texture_safe 同口径：X=A、Y=G、
    Z=sqrt(1-X^2-Y^2)。源目录已修好，这里是兜底。
    """
    src = os.path.join(SRC, name)
    if not os.path.exists(src):
        stem = name[:-5]  # 去 .png；源目录带 @pid 后缀
        found = [f for f in os.listdir(SRC) if f.split(" @")[0] == stem and f.endswith(".png")]
        if not found:
            return False
        src = os.path.join(SRC, found[0])
    dst = os.path.join(DST, name)
    im = Image.open(src).convert("RGBA")
    st = [ImageStat.Stat(im.getchannel(i)).mean[0] for i in (0, 1, 2)]
    if not (st[0] > 200 and 110 < st[1] < 150 and 110 < st[2] < 150
            and abs(st[1] - st[2]) < 3):
        Image.open(src).convert("RGB").save(dst)
        return False
    x = im.getchannel(3)
    y = im.getchannel(1)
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


def main() -> int:
    for src, prefix, smooth in JOBS:
        im = Image.open(os.path.join(SRC, src)).convert("RGBA")
        a = np.asarray(im).astype(np.float32)
        met = a[:, :, 0]
        rou = 255.0 - a[:, :, 3] * smooth
        gray(met).save(os.path.join(DST, prefix + "_Metallic.png"))
        gray(rou).save(os.path.join(DST, prefix + "_Roughness.png"))
        print("bake %s: metallic mean=%.1f  roughness mean=%.1f (smooth=%.2f)" % (
            prefix, met.mean(), rou.mean(), smooth))
    for name, normal in IMPORTS:
        if normal:
            rebuilt = copy_normal_safe(name)
            print("copy normal %s (channel rebuilt=%s)" % (name, rebuilt))
        write_import(name, normal)
        print("import %s (normal=%s) %s" % (name, normal, md5_res(name)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
