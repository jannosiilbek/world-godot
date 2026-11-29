shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap;

// Grass blades: tapered strips bent by wind, darker at the root (self-shadowing),
// with per-blade colour variation from the instance's custom data.
// Blades near a "pusher" (a person's feet, a ball, the car's footprint; set each frame by
// world/main.gd) bend away and flatten, so nothing stands inside the grass.

uniform vec3 base_color : source_color = vec3(0.33, 0.4, 0.14);
uniform vec3 tip_color : source_color = vec3(0.62, 0.66, 0.32);
uniform float wind_strength = 0.06;
uniform float wind_speed = 1.4;
uniform vec2 wind_direction = vec2(0.8, 0.6);
uniform vec4 pushers[24]; // xyz ground point, w radius; w = 0 unused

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

	float press = 0.0;
	vec2 away = vec2(0.0);
	for (int i = 0; i < 24; i++) {
		vec4 p = pushers[i];
		if (p.w <= 0.0 || abs(p.y - world.y) > 0.6) {
			continue;
		}
		vec2 d = world.xz - p.xz;
		float k = 1.0 - smoothstep(p.w * 0.6, p.w, length(d));
		if (k > press) {
			press = k;
			away = length(d) > 0.001 ? normalize(d) : vec2(1.0, 0.0);
		}
	}
	if (press > 0.0) {
		// lay the blade over, away from the pusher, keeping its length
		vec3 local_away = normalize(inverse(mat3(MODEL_MATRIX)) * vec3(away.x, 0.0, away.y));
		float lay = press * 1.35;
		float h = VERTEX.y;
		VERTEX.xz += local_away.xz * h * sin(lay);
		VERTEX.y = h * cos(lay);
	}
}

void fragment() {
	vec3 col = mix(base_color, tip_color, height) * mix(0.8, 1.15, tint);
	ALBEDO = col * mix(0.7, 1.0, height); // roots sit in shadow
	ROUGHNESS = 0.85;
	SPECULAR = 0.25;
	BACKLIGHT = vec3(0.25, 0.3, 0.1) * height;
}
