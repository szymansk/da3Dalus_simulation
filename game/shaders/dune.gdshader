shader_type spatial;

#include "res://shaders/dune_ground.gdshaderinc"
#include "res://shaders/sunlight.gdshaderinc"

varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = NORMAL;
}

float ripples(vec2 p) {
	float bend = 5.0 * noise(p / 11.0) + 2.0 * noise(p / 2.7);
	return sin(p.x * 48.0 + p.y * 7.0 + bend * 3.5);
}

void fragment() {
	vec2 p = world_position.xz;
	float height = world_position.y;
	float distance_to_eye = length(VERTEX);
	vec3 up = normalize(world_normal);
	float cover = grass_cover(p, height);
	float close = 1.0 - smoothstep(12.0, 60.0, distance_to_eye);
	float near = 1.0 - smoothstep(60.0, 260.0, distance_to_eye);

	vec3 sand = sand_color(p);
	sand *= mix(vec3(1.0), 0.55 + 0.45 * texture(soil_texture, p / 1.7).rgb, near * 0.6);
	// Tide marks with shells and weed on the beach.
	float mark = abs(height - 1.15 - 0.35 * noise(p / 40.0)) + 0.3 * noise(p / 0.7);
	sand *= mix(0.6, 1.0, smoothstep(0.12, 0.22, mark));
	if (close > 0.0) {
		float step_size = 0.012;
		float here = ripples(p);
		vec2 slope = vec2(ripples(p + vec2(step_size, 0.0)) - here, ripples(p + vec2(0.0, step_size)) - here);
		float calm = close * (1.0 - cover) * smoothstep(1.2, 2.0, height) * smoothstep(0.35, 0.6, noise(p / 17.0));
		up = normalize(up - vec3(slope.x, 0.0, slope.y) * 0.22 * calm);
	}
	// Dunes far away: clumps of grass too small to see one by one.
	float clumps = noise(p / 5.3) * 0.6 + noise(p / 1.3) * 0.4;
	vec3 grass = marram_color(p) * mix(0.72, 0.35 + 1.0 * clumps, near);
	grass *= mix(vec3(1.0), texture(meadow_texture, p / 1.3).rgb * 2.0, near * 0.6);
	float covered = smoothstep(0.25, 0.65, cover + (clumps - 0.5) * 0.9 * near);
	vec3 color = mix(sand, grass, covered);
	// Heath and low bushes behind the dunes.
	float heath = smoothstep(120.0, 260.0, p.x) * smoothstep(0.45, 0.6, noise(p / 170.0));
	color = mix(color, mix(vec3(0.10, 0.13, 0.05), vec3(0.17, 0.11, 0.11), noise(p / 29.0)), heath * covered);

	// The swash runs up the beach and leaves it wet.
	float rush = 0.24 + 0.15 * sin(TIME * 0.75 + 1.3 * sin(p.y / 41.0) + p.y / 97.0) + 0.09 * sin(p.y / 13.0 + 1.7 * sin(p.y / 29.0) + TIME * 0.21);
	float wet = 1.0 - smoothstep(0.45, 0.95, height + 0.3 * (noise(p / 23.0) - 0.5));
	float film = 1.0 - smoothstep(rush - 0.02, rush + 0.01, height);
	color *= mix(1.0, 0.42, wet);
	float foam_edge = smoothstep(0.09, 0.0, abs(height - rush + 0.04)) * smoothstep(0.35, 0.55, noise(p / 1.7 + TIME * 0.02));
	color = mix(color, vec3(0.80, 0.82, 0.80), foam_edge * 0.85);
	NORMAL = normalize((VIEW_MATRIX * vec4(mix(up, vec3(0.0, 1.0, 0.0), 0.8 * film), 0.0)).xyz);
	ALBEDO = color;
	ROUGHNESS = mix(mix(1.0, 0.45, wet), 0.12, film * (1.0 - foam_edge));
	SPECULAR = mix(0.1, 0.5, wet);
}

void light() {
	float sun = light_through_clouds(world_position.xz) * ATTENUATION;
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * sun * LIGHT_COLOR / PI;
}
