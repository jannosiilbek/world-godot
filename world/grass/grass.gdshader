shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap;

// Grass blades: tapered strips bent by wind, darker at the root (self-shadowing),
// with per-blade colour variation from the instance's custom data.

uniform vec3 base_color : source_color = vec3(0.33, 0.4, 0.14);
uniform vec3 tip_color : source_color = vec3(0.62, 0.66, 0.32);
uniform float wind_strength = 0.06;
uniform float wind_speed = 1.4;
uniform vec2 wind_direction = vec2(0.8, 0.6);

varying float height;
varying float tint;

void vertex() {
	height = UV.y; // 0 at the root, 1 at the tip
	tint = INSTANCE_CUSTOM.r;
	vec3 world = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float gust = sin(TIME * wind_speed + dot(world.xz, wind_direction) * 0.35)
		+ 0.5 * sin(TIME * wind_speed * 2.3 + world.x * 1.7);
	float bend = wind_strength * gust * height * height;
	VERTEX.xz += normalize(wind_direction) * bend;
	VERTEX.y -= bend * bend * 0.5;
}

void fragment() {
	vec3 col = mix(base_color, tip_color, height) * mix(0.8, 1.15, tint);
	ALBEDO = col * mix(0.7, 1.0, height); // roots sit in shadow
	ROUGHNESS = 0.85;
	SPECULAR = 0.25;
	BACKLIGHT = vec3(0.25, 0.3, 0.1) * height;
}
