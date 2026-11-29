# World (Godot)

A small 3D world with realistic people, built with **Godot 4.7** and **Jolt physics**.
Four people (Microsoft Rocketbox scans) walk around on their own with motion-captured animation.
Click or tap one to take control, send them into the car, and drive it on Jolt vehicle physics.

**Play in the browser:** https://jannosiilbek.github.io/world-godot/
**Download (macOS, Windows, Linux):** [latest release](https://github.com/jannosiilbek/world-godot/releases/latest)

| Control | Action |
| --- | --- |
| Click or tap a person | Take control (others keep wandering) |
| Click or tap the ground | Selected person walks there, or the car drives there |
| Click or tap the car (person selected) | They walk to the driver's door, open it and get in |
| WASD / arrows | Move the person, or drive the car |
| Shift | Run |
| Space | Jump, or brake in the car |
| E | Wave, or get out of the car |
| Drag / scroll | Look around / zoom |
| Esc | Release |

The browser build uses Godot's Compatibility renderer (WebGL 2), which has no real-time SSAO, SSIL or
volumetric effects. To make up for it, lighting is **baked** (LightmapGI: soft shadows, bounced light
and ambient occlusion on the static world, probes for the people), the ground has **3D grass blades**
swaying in the wind, faces use 2048 px textures and skin uses a wrapped, rim-lit material.
The desktop builds use Forward+ and add real-time SSAO/SSIL on top.

## Nothing passes through anything

Each visible moving part is a physics body:

- **People:** every person has a capsule for walking, plus solid limbs (`characters/human/limb_colliders.gd`). Head, torso, arms, hands and legs are kinematic bodies that follow the animated skeleton every physics step, so they push balls and stop doors.
- **The car door:** it is a rigid body on a Jolt hinge, swung by a torque motor (`vehicles/car/car.gd`). Anyone in its way stops it.
- **Getting in:** the person waits clear of the door while it swings, sits on the sill, swings the legs in and slides into the seat. Feet go to the pedals and hands to the steering wheel by IK (TwoBoneIK3D).
- **Hit by the car:** a person goes limp as a ragdoll (`characters/human/ragdoll.gd`). They're thrown, fall and come to rest under Jolt physics, then get up. A slow bump only pushes them aside.
- **The driver:** sits back in the seat with fists closed round the steering wheel (`characters/human/hand_grip.gd`). They let go before getting out.
- **The camera:** it stops at walls, the car and other people, never inside them.
- **Feet:** they stand on the real ground. The walking capsule glides up stairs on a smooth slope, so a foot placer (`characters/human/foot_placer.gd`) casts a ray under each foot against the true steps. IK then moves the foot there and lowers the hips when needed.
- **Grass:** it bends away from people, balls and the car (`world/grass/grass.gdshader`, fed by `world/main.gd`).
- **Obstacles:** someone walking head-on into a pillar or wall steps round it, towards the side their goal is on.

To measure it, `godot --headless --path . --script res://tools/audit_clipping.gd` runs every interaction and prints the deepest overlap between any two bodies. `tools/audit_car.gd` checks the car in detail. It measures the driver against the glass, roof, door trim and steering wheel while getting in, driving and getting out, and the tyres against the wheel arches and the ground. Anything over about 2 cm would be visible.

## Run from source

1. Install [Godot 4.7.2](https://godotengine.org/download) (standard, not .NET).
2. Open `project.godot` in Godot and press **F5**, or from a terminal:

```sh
godot --path .
```

## Project layout

Folders are organised by feature, following the Godot manual's
[project organization](https://docs.godotengine.org/en/stable/tutorials/best_practices/project_organization.html)
guide: each feature's scene, script and assets live together, in `snake_case`.

| Path | What it holds |
| --- | --- |
| `characters/human/` | `Human` (CharacterBody3D) with its control API, avatars and motion-capture clips |
| `characters/player/` | `PlayerController`: keyboard input to a `Human` |
| `characters/ai/` | `WanderBrain`: simple AI that walks people around |
| `vehicles/car/` | `Car` (VehicleBody3D): wheels, doors, autopilot to a point, boarding; `CarController` for keys |
| `camera/` | Third-person orbit camera |
| `items/` | Crates, balls, pillars, stairs, ramp, block, with shared materials and textures |
| `world/` | Main scene, environment (sky, sun, fog), people list |
| `ui/` | HUD and the tap target marker |
| `tests/` | Headless test runner (`godot --headless --script res://tests/test_runner.gd`) |
| `tools/` | Project settings, grass generation, and the Rocketbox → glTF export (Blender) |
| `addons/lightmap_baker/` | Editor plugin that bakes the lightmap from the command line |
| `.claude/skills/` | Godot agent skills ([gamedev-skills](https://github.com/gamedev-skills/awesome-gamedev-agent-skills)); see `AGENTS.md` |

### Driving a person from code

Every person has the same small API, whether the keyboard, an AI or a script drives it:

```gdscript
var sam: Human = $People/Sam
sam.go_to(Vector3(6, 0, -3))          # walks there and emits `arrived(true)`
sam.move(Vector3.FORWARD, true)       # run in a direction until told otherwise
sam.jump()
sam.wave()
sam.stop()
```

Add a person: one line in `PEOPLE` in `world/main.gd`. Add an item: a scene under `items/`,
instanced in `world/main.tscn`.

## Quality checks

CI (`.github/workflows/ci.yml`) runs on every push and pull request:

- `gdformat --check` and `gdlint` ([gdtoolkit](https://github.com/Scony/godot-gdscript-toolkit))
- headless import, a scene/resource path check, a compile check of every script
- the test runner (exits non-zero on failure)
- a headless run of the main scene that fails on any `ERROR` line
- exports for Web, macOS, Windows and Linux; `main` deploys the web build to GitHub Pages,
  and a `v*` tag publishes a release with all four builds.

Run the same locally with the commands in [`AGENTS.md`](AGENTS.md).

## Baked data

Godot can only bake lightmaps inside the editor (it needs a GPU), so the baked files are committed
and CI uses them as they are. After changing static geometry or the sun, re-bake and commit:

```sh
BAKE_LIGHTMAPS=1 godot --editor --path .                       # writes world/main.lmbake + main.exr
godot --path . --script res://tools/build_grass.gd              # writes world/grass/grass_multimesh.res
```

## Assets

People and animation come from Microsoft Rocketbox (MIT); sky and surfaces are CC0.
See [`CREDITS.md`](CREDITS.md). To rebuild the character files, download the Rocketbox sources
into `tools/rocketbox/src` (see the header of `tools/rocketbox/export.py`) and run
`blender -b -P tools/rocketbox/export.py -- avatars Male_Adult_01 ...` and `-- clips male female`.

## Licence

Code: MIT, see [`LICENSE`](LICENSE). Assets: see [`CREDITS.md`](CREDITS.md).
