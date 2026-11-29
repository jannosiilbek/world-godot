# Builds GLBs for the world from Microsoft Rocketbox (MIT) FBX sources.
#
#   blender -b -P tools/rocketbox/export.py -- avatars Male_Adult_01 Female_Adult_01 ...
#       -> characters/human/models/<avatar>.glb          skinned avatar, no animations
#   blender -b -P tools/rocketbox/export.py -- clips male|female
#       -> characters/human/animations/<set>/<clip>.glb + meta.json
#
# Sources (not committed) are downloaded into tools/rocketbox/src:
#   src/<Avatar>/<Avatar>[_facial].fbx + src/<Avatar>/Textures/*   (Assets/Avatars/Adults/<Avatar>/Export + Textures)
#   src/anims/m_*.fbx and src/anims_f/f_*.fbx                 (Assets/Animations/all_animations_max_motextr_*)
# Idles and the wave come from the "static" set, walk/run/starts/stops from "xy", turns from "xyz".
#
# Clips keep their own rest pose (the Rocketbox sets differ), so they are retargeted at runtime
# by bone name instead of copying Blender actions across rigs.
import bpy, sys, os, json

ROOT = os.path.dirname(os.path.abspath(__file__))  # tools/rocketbox
SRC = os.path.join(ROOT, "src")  # downloaded sources, not committed
OUT = os.path.join(ROOT, "..", "..", "characters", "human")
TEX = int(os.environ.get("ROCKETBOX_TEXTURE_SIZE", "1024"))
FACE_TEX = int(os.environ.get("ROCKETBOX_FACE_TEXTURE_SIZE", "2048"))  # faces are seen up close

CLIPS = {  # name in the game -> Rocketbox clip suffix (prefixed m_ / f_)
    "idle": "idle_neutral_01",
    "walk": "walk_neutral_01",
    "run": "run_neutral_01",
    "wave": "wave_01",
    "sit": "sit_chair_idle_neutral_01",
}
SETS = {"male": ("anims", "m_"), "female": ("anims_f", "f_")}
OPTS = dict(use_anim=True, ignore_leaf_bones=True, automatic_bone_orientation=False, global_scale=1.0)
GLTF = dict(export_format="GLB", export_apply=False, export_yup=True)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


# facial blendshapes kept from the 176 in the *_facial.fbx (the rest would bloat the file)
FACE_KEYS = {
    "AK_09_EyeBlinkLeft": "blinkL", "AK_10_EyeBlinkRight": "blinkR",
    "AK_19_EyeSquintLeft": "squintL", "AK_20_EyeSquintRight": "squintR",
    "AK_03_BrowInnerUp": "browUp", "AK_25_JawOpen": "jawOpen",
    "AK_44_MouthSmileLeft": "smileL", "AK_45_MouthSmileRight": "smileR",
}


def export_avatar(avatar):
    reset()
    facial = os.path.join(SRC, avatar, f"{avatar}_facial.fbx")
    plain = os.path.join(SRC, avatar, f"{avatar}.fbx")
    bpy.ops.import_scene.fbx(filepath=facial if os.path.exists(facial) else plain, **{**OPTS, "use_anim": False})
    for o in bpy.data.objects:
        keys = o.data.shape_keys.key_blocks if o.type == "MESH" and o.data.shape_keys else None
        if not keys:
            continue
        o.active_shape_key_index = 0
        for k in list(keys)[1:]:
            if k.name in FACE_KEYS:
                k.name = FACE_KEYS[k.name]
            else:
                o.shape_key_remove(k)
    for img in bpy.data.images:  # TGA -> smaller WebP; faces keep more detail
        source = os.path.splitext(os.path.basename(img.filepath))[0] or img.name
        img.name = source  # e.g. m014_head_color instead of "Map #4"
        size = FACE_TEX if "_head_" in source.lower() else TEX
        if img.size[0] > size:
            img.scale(size, size)
    os.makedirs(os.path.join(OUT, "models"), exist_ok=True)
    path = os.path.join(OUT, "models", f"{avatar.lower()}.glb")
    bpy.ops.export_scene.gltf(
        filepath=path, export_animations=False, export_morph=True, export_morph_normal=False,
        export_image_format="WEBP", export_image_quality=85, **GLTF,
    )
    print("WROTE", path, os.path.getsize(path))


def export_clips(set_name):
    folder, prefix = SETS[set_name]
    out_dir = os.path.join(OUT, "animations", set_name)
    os.makedirs(out_dir, exist_ok=True)
    meta = {}
    for name, clip in CLIPS.items():
        reset()
        bpy.ops.import_scene.fbx(filepath=os.path.join(SRC, folder, f"{prefix}{clip}.fbx"), **OPTS)
        for o in list(bpy.data.objects):
            if o.type != "ARMATURE":
                bpy.data.objects.remove(o, do_unlink=True)
        arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
        action = arm.animation_data.action
        action.name = name
        # gait phase (0..1) where the left foot is furthest ahead of the right; glTF +Z = Blender -Y
        f0, f1 = int(action.frame_range[0]), int(action.frame_range[1])
        best, best_f = -1e9, f0
        for f in range(f0, f1 + 1):
            bpy.context.scene.frame_set(f)
            l = arm.matrix_world @ arm.pose.bones["Bip01 L Foot"].head
            r = arm.matrix_world @ arm.pose.bones["Bip01 R Foot"].head
            if -(l.y - r.y) > best:
                best, best_f = -(l.y - r.y), f
        meta[name] = {"leftForwardPhase": (best_f - f0) / max(1, f1 - f0)}
        path = os.path.join(out_dir, f"{name}.glb")
        bpy.ops.export_scene.gltf(
            filepath=path,
            export_animations=True,
            export_animation_mode="ACTIVE_ACTIONS",
            export_force_sampling=True,
            export_optimize_animation_size=True,
            **GLTF,
        )
        print("WROTE", path, os.path.getsize(path))
    with open(os.path.join(out_dir, "meta.json"), "w") as fh:
        json.dump(meta, fh, indent=1)


args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
if args[:1] == ["avatars"]:
    for a in args[1:]:
        export_avatar(a)
elif args[:1] == ["clips"]:
    for s in args[1:]:
        export_clips(s)
else:
    raise SystemExit("usage: -- avatars <Name...> | -- clips male|female")
