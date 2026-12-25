shader_type spatial;
render_mode diffuse_lambert_wrap, specular_disabled, cull_back;

uniform vec2 wind = vec2(0.0);

varying vec3 tint;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float strength = clamp(length(wind) / 10.0, 0.0, 1.5);
	vec2 direction = strength > 0.001 ? normalize(wind) : vec2(1.0, 0.0);
	float sway = strength * VERTEX.y * VERTEX.y * (0.02 + 0.014 * sin(TIME * 1.7 + origin.x * 0.13 + origin.z * 0.17) + 0.004 * sin(TIME * 7.0 + VERTEX.x * 30.0));
	vec3 world_offset = vec3(direction.x, 0.0, direction.y) * sway;
	VERTEX += inverse(mat3(MODEL_MATRIX)) * world_offset * length(MODEL_MATRIX[1].xyz);
	tint = COLOR.rgb * (0.75 + 0.5 * INSTANCE_CUSTOM.x) * mix(vec3(1.12, 1.0, 0.85), vec3(0.9, 1.0, 1.0), INSTANCE_CUSTOM.y);
}

void fragment() {
	ALBEDO = tint * tint * 1.6;
	ROUGHNESS = 1.0;
	BACKLIGHT = tint * 0.12;
}
