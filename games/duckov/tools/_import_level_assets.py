"""Import one Duckov level's scene + meshes from the preview project.

The preview project (GodotAssetPreview/duckov) already holds every level as a
plain-text tscn referencing res://models/<mesh> @<PathID>.obj. This copies the
scene plus the meshes it needs into warducks under art/level/, rewriting the
resource paths, and emits the matching .import sidecars so Godot does not have
to re-guess import settings.

Meshes that another level already brought in are skipped, so importing a second
level only adds what is missing.

Usage:
  python tools/_import_level_assets.py 10 [--apply]
  godot --headless --path <proj> --import      # afterwards, to build .mesh
"""
import hashlib
import os
import shutil
import sys

PROJ = r"D:\GodotProject\warducks"
PREVIEW = r"D:\GodotProject\GodotAssetPreview\duckov"
GAME_DIR = os.path.join(PROJ, "games", "duckov")
MESH_DIR = os.path.join(GAME_DIR, "art", "level", "meshes")
LEVEL_DIR = os.path.join(GAME_DIR, "art", "level")
SRC_MODELS = os.path.join(PREVIEW, "models")
SRC_SCENES = os.path.join(PREVIEW, "scenes")

SRC_RES = "res://models/"
DST_RES = "res://games/duckov/art/level/meshes/"


def md5_of_res(path: str) -> str:
    return hashlib.md5(path.encode("utf-8")).hexdigest()


def main() -> int:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    apply = "--apply" in sys.argv
    level = args[0] if args else "10"

    src_scene = os.path.join(SRC_SCENES, "unity_level%s.tscn" % level)
    text = open(src_scene, encoding="utf-8", errors="replace").read()

    names = []
    seen = set()
    for part in text.split('path="%s' % SRC_RES):
        if '"' not in part:
            continue
        fname = part.split('"', 1)[0]
        if fname.endswith(".obj") and fname not in seen:
            seen.add(fname)
            names.append(fname)

    have, missing, no_src = [], [], []
    for fname in names:
        dst = os.path.join(MESH_DIR, fname)
        if os.path.exists(dst):
            have.append(fname)
        elif os.path.exists(os.path.join(SRC_MODELS, fname)):
            missing.append(fname)
        else:
            no_src.append(fname)

    size = sum(os.path.getsize(os.path.join(SRC_MODELS, f)) for f in missing)
    print("level%-3s 引用 obj : %d" % (level, len(names)))
    print("  已存在(共享)   : %d" % len(have))
    print("  需要新增       : %d  (%.1f MB)" % (len(missing), size / 1048576.0))
    print("  预览工程里没有 : %d" % len(no_src))
    for f in no_src[:10]:
        print("    ! %s" % f)
    if not apply:
        print("\n(dry run, pass --apply to copy)")
        return 0

    os.makedirs(MESH_DIR, exist_ok=True)
    for fname in missing:
        shutil.copyfile(os.path.join(SRC_MODELS, fname),
                        os.path.join(MESH_DIR, fname))
        _write_import(fname)
    print("copied %d meshes" % len(missing))

    out_scene = os.path.join(LEVEL_DIR, "unity_level%s.tscn" % level)
    with open(out_scene, "w", encoding="utf-8", newline="\n") as f:
        f.write(text.replace('path="%s' % SRC_RES, 'path="%s' % DST_RES))
    print("wrote %s" % out_scene)
    return 0


def _write_import(fname: str) -> None:
    src_imp = os.path.join(SRC_MODELS, fname + ".import")
    dst_imp = os.path.join(MESH_DIR, fname + ".import")
    if os.path.exists(src_imp):
        body = open(src_imp, encoding="utf-8", errors="replace").read()
        old = md5_of_res(SRC_RES + fname)
        new = md5_of_res(DST_RES + fname)
        body = body.replace(old, new).replace(SRC_RES, DST_RES)
    else:
        body = _default_import(fname)
    with open(dst_imp, "w", encoding="utf-8", newline="\n") as f:
        f.write(body)


def _default_import(fname: str) -> str:
    h = md5_of_res(DST_RES + fname)
    mesh = "res://.godot/imported/%s-%s.mesh" % (fname, h)
    return """[remap]

importer="wavefront_obj"
importer_version=1
type="Mesh"
path="%(mesh)s"

[deps]

files=["%(mesh)s"]

source_file="%(src)s"
dest_files=["%(mesh)s"]

[params]

generate_tangents=true
generate_lods=true
generate_shadow_mesh=true
generate_lightmap_uv2=false
generate_lightmap_uv2_texel_size=0.2
scale_mesh=Vector3(1, 1, 1)
offset_mesh=Vector3(0, 0, 0)
force_disable_mesh_compression=false
""" % {"mesh": mesh, "src": DST_RES + fname}


if __name__ == "__main__":
    raise SystemExit(main())
