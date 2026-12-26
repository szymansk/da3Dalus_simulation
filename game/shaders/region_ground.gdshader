shader_type spatial;

// Real ground: heights from a survey, colours from aerial photos. Far away the woods are part of the surface.
#include "res://shaders/sunlight.gdshaderinc"

uniform sampler2D height_map : filter_nearest, repeat_disable;
uniform sampler2D slope_map : filter_linear, repeat_disable;  // slope to the east and south, 0.5 = level
uniform sampler2D canopy_map : filter_linear, repeat_disable;
uniform sampler2D water_map : filter_linear, repeat_disable;
uniform sampler2D region_photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D chunk_photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D noise_texture : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D meadow_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D soil_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec2 region_size;
uniform float cell = 4.0;
uniform float has_chunk_photo = 0.0;
uniform vec2 chunk_corner;  // north-west
uniform vec3 eye;
uniform float tree_distance = 1400.0;

varying vec2 place;
varying float canopy_share;

vec2 node_uv(vec2 p) {
	// Rows of the maps run from south to north.
	vec2 nodes = region_size / cell + 1.0;
	vec2 node = vec2(p.x + region_size.x * 0.5, region_size.y * 0.5 - p.y) / cell;
	return (node + 0.5) / nodes;
}

vec2 canopy_uv(vec2 p) {
	vec2 nodes = vec2(textureSize(canopy_map, 0));
	vec2 node = vec2(p.x + region_size.x * 0.5, region_size.y * 0.5 - p.y) / region_size * (nodes - 1.0);
	return (node + 0.5) / nodes;
}

float canopy(vec2 p) { return textureLod(canopy_map, canopy_uv(p), 0.0).r; }

void vertex() {
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	canopy_share = smoothstep(tree_distance * 0.85, tree_distance * 1.05, distance(place, eye.xz));
	VERTEX.y = textureLod(height_map, node_uv(place), 0.0).r + canopy_share * canopy(place) - COLOR.r * 12.0;
}

void fragment() {
	vec2 slope = (texture(slope_map, node_uv(place)).rg - 0.5) * 4.0;
	if (canopy_share > 0.0) {
		slope += canopy_share * 0.6 * vec2(canopy(place + vec2(12.0, 0.0)) - canopy(place - vec2(12.0, 0.0)), canopy(place + vec2(0.0, 12.0)) - canopy(place - vec2(0.0, 12.0))) / 24.0;
	}
	vec3 up = normalize(vec3(-slope.x, 1.0, -slope.y));
	float distance_to_eye = length(VERTEX);
	vec3 color = texture(region_photo, place / region_size + 0.5).rgb;
	if (has_chunk_photo > 0.0) {
		color = mix(color, texture(chunk_photo, (place - chunk_corner) / 1000.0).rgb, has_chunk_photo);
	}
	// The photo already holds the light of its day, so it is taken back a little.
	color = pow(color, vec3(0.95)) * 1.05;
	float near = 1.0 - smoothstep(40.0, 160.0, distance_to_eye);
	if (near > 0.0) {
		float green = smoothstep(0.0, 0.06, (color.g - max(color.r, color.b) * 0.97) / max(color.g, 0.02));
		vec3 grass = texture(meadow_texture, place / 1.1).rgb + texture(meadow_texture, place / 3.7).rgb;
		vec3 bare = 0.65 + 0.7 * vec3(texture(noise_texture, place / 1.7).r);
		color *= mix(vec3(1.0), mix(bare, grass, green), near * 0.8);
	}
	float water = smoothstep(0.4, 0.6, texture(water_map, node_uv(place)).r);
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
	if (water > 0.0) {
		vec2 drift = vec2(TIME * 0.35, TIME * 0.2);
		float fade = 1.0 / (1.0 + distance_to_eye / 350.0);
		vec2 ripple = vec2(texture(noise_texture, (place + drift) / 19.0).r - texture(noise_texture, (place + drift + vec2(0.6, 0.0)) / 19.0).r,
				texture(noise_texture, (place - drift.yx) / 13.0).r - texture(noise_texture, (place - drift.yx + vec2(0.0, 0.6)) / 13.0).r);
		up = normalize(mix(up, vec3(ripple.x * fade, 1.0, ripple.y * fade), water));
		color = mix(color, color * 0.55, water);
		ROUGHNESS = mix(1.0, 0.12, water);
		SPECULAR = mix(0.1, 0.5, water);
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(up, 0.0)).xyz);
	ALBEDO = color;
}

void light() {
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * ATTENUATION * LIGHT_COLOR / PI * light_through_clouds(place);
}
