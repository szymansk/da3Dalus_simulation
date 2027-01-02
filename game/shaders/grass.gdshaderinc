// Tufts in a square that moves with the camera. Every tuft keeps its place in the world.
#ifdef DUNE
#include "res://shaders/dune_ground.gdshaderinc"
#else
#include "res://shaders/ground.gdshaderinc"
#endif
#include "res://shaders/sunlight.gdshaderinc"

uniform sampler2D height_map : filter_nearest, repeat_disable;
uniform float height_map_half = 2048.0;
uniform float height_map_cell = 8.0;
uniform float patch_size = 60.0;
uniform vec3 eye = vec3(0.0);
uniform vec2 wind = vec2(0.0);

varying vec3 color;
varying vec2 place;

float ground_height(vec2 p) {
	vec2 grid = (vec2(p.x, -p.y) + height_map_half) / height_map_cell;  // rows run north
	ivec2 cell = ivec2(floor(grid));
	vec2 f = fract(grid);
	float a = texelFetch(height_map, cell, 0).r, b = texelFetch(height_map, cell + ivec2(1, 0), 0).r;
	float c = texelFetch(height_map, cell + ivec2(0, 1), 0).r, d = texelFetch(height_map, cell + ivec2(1, 1), 0).r;
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void vertex() {
	vec2 slot = INSTANCE_CUSTOM.xy * patch_size;
	place = slot + patch_size * round((eye.xz - slot) / patch_size);
	float away = length(place - eye.xz);
	float base = ground_height(place);
#ifdef DUNE
	float mown = 0.0;
	float cover = grass_cover(place, base);
	float tall = (0.25 + 0.5 * noise(place / 9.0)) * (0.6 + 0.7 * INSTANCE_CUSTOM.z) * smoothstep(0.35, 0.75, cover);
#else
	vec2 runway = abs(place) - runway_half_size;
	float mown = 1.0 - smoothstep(-0.15, 0.15, max(runway.x, runway.y));
	float yard = 1.0 - smoothstep(-2.0, 2.0, max(abs(place.x) - 95.0, abs(place.y + 4.0) - 34.0));
	float clumps = noise(place / 9.0);
	float tall = mix(mix(0.12 + 0.22 * clumps, 0.075 + 0.05 * clumps, yard), 0.028, mown) * (0.6 + 0.8 * INSTANCE_CUSTOM.z);
#endif
	float near = 1.0 - smoothstep(0.34, 0.48, away / patch_size);
	tall *= near;
	float turn = INSTANCE_CUSTOM.w * 6.2831;
	vec3 blade = vec3(VERTEX.x * cos(turn) - VERTEX.z * sin(turn), VERTEX.y, VERTEX.x * sin(turn) + VERTEX.z * cos(turn));
	blade.xz *= (0.5 + tall * 2.0) * near;
	float speed = length(wind);
	float gust = 0.5 + 0.5 * sin(dot(place, wind) / max(speed, 0.1) * 0.7 - TIME * (1.5 + speed * 0.8)) + 0.25 * sin(TIME * 9.0 + place.x * 13.0);
	blade.xz += wind * 0.05 * gust * VERTEX.y * VERTEX.y * smoothstep(0.03, 0.2, tall);
	blade.y *= tall;
	VERTEX = vec3(place.x, base, place.y) + blade;
	NORMAL = normalize(vec3(blade.x * 0.5, 1.0, blade.z * 0.5));
	color = ground_color(place, base, vec3(0.0, 1.0, 0.0), false, 20.0, 0.0);
#ifdef DUNE
	color = marram_color(place) * 0.85;
#endif
	color = mix(color, vec3(0.30, 0.27, 0.12), 0.35 * smoothstep(0.75, 1.0, INSTANCE_CUSTOM.z) * (1.0 - mown));
	color *= mix(0.6, 1.35, UV.y) * (0.8 + 0.4 * fract(INSTANCE_CUSTOM.w * 17.0));
}

void fragment() {
	ALBEDO = color;
	ROUGHNESS = 1.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
}

void light() {
	float through = 0.25 * max(dot(-VIEW, LIGHT), 0.0);
	DIFFUSE_LIGHT += (max(dot(NORMAL, LIGHT), 0.0) + through) * ATTENUATION * LIGHT_COLOR / PI * light_through_clouds(place);
}
