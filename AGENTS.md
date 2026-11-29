# Working on this project (for AI agents)

Godot 4.7, GDScript, Jolt physics. Skills for this engine are in `.claude/skills`
(from gamedev-skills/awesome-gamedev-agent-skills). Read the matching skill before changing:
scenes (`godot-nodes-scenes`), scripts (`godot-gdscript`), physics (`godot-physics`),
animation (`godot-animation`), 3D look (`godot-3d-essentials`), tests (`godot-gdscript-headless-testing`),
exports (`godot-export`).

Before finishing a change, run what CI runs:

```sh
godot --headless --path . --import
python3 .claude/skills/godot-nodes-scenes/scripts/check_godot_project.py .
godot --headless --path . --script .claude/skills/godot-gdscript/assets/check_scripts_compile.gd
godot --headless --path . --script res://tests/test_runner.gd
uvx --from "gdtoolkit==4.*" gdformat addons camera characters tests tools ui vehicles world
uvx --from "gdtoolkit==4.*" gdlint .
```

Conventions: snake_case files and folders, PascalCase node names, typed GDScript, one feature per
folder (scene + script + its assets), third-party code in `addons/`.
