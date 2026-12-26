shader_type spatial;
render_mode cull_disabled;

// Surveyed buildings: roofs carry the aerial photo, walls get plaster and rows of windows.
#include "res://shaders/sunlight.gdshaderinc"
#include "res://shaders/aerial_photo.gdshaderinc"

uniform sampler2D chunk_photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D region_photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D plaster_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D noise_texture : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec2 region_size;
uniform vec2 chunk_corner;
uniform float has_chunk_photo = 0.0;

varying vec3 world_position;

vec3 wall_color(float pick) {
	float shade = fract(pick * 37.0);
	vec3 color = pick < 0.5 ? vec3(0.80, 0.78, 0.73) : pick < 0.68 ? vec3(0.77, 0.70, 0.56) : pick < 0.83 ? vec3(0.64, 0.64, 0.62) : pick < 0.94 ? vec3(0.68, 0.55, 0.46) : vec3(0.52, 0.36, 0.29);
	return color * color * (0.8 + 0.4 * shade);
}

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float distance_to_eye = length(VERTEX);
	ROUGHNESS = 0.9;
	SPECULAR = 0.2;
	if (UV.x < -0.5) {
		vec3 near_photo = texture(chunk_photo, (world_position.xz - chunk_corner) / 1000.0).rgb;
		ALBEDO = photo_surface(mix(texture(region_photo, world_position.xz / region_size + 0.5).rgb, near_photo, has_chunk_photo));
	} else {
		float pick = fract(UV2.x), wall_height = UV2.y;
		vec3 color = wall_color(pick) * 1.6 * texture(plaster_texture, UV / 2.0).rgb;
		color *= 0.85 + 0.3 * texture(noise_texture, UV / 11.0).r;
		color *= mix(0.72, 1.0, smoothstep(0.0, 1.2, UV.y));
		float is_hall = step(1.0, UV2.x) + step(wall_height, 2.6);
		color = mix(color, vec3(dot(color, vec3(0.33))) * 0.9, 0.7 * step(1.0, UV2.x));
		float story = 2.9 + 0.5 * fract(pick * 13.0), bay = 2.4 + 1.4 * fract(pick * 53.0);
		vec2 at = vec2(fract(UV.x / bay), fract(UV.y / story));
		float blur = clamp(fwidth(UV.x) / bay + fwidth(UV.y) / story, 0.0, 1.0);
		vec2 from_middle = abs(at - vec2(0.5, 0.55)) * vec2(bay, story);
		float glass = (1.0 - smoothstep(-0.02, 0.02 + blur, from_middle.x - 0.5)) * (1.0 - smoothstep(-0.02, 0.02 + blur, from_middle.y - 0.68));
		float frame = (1.0 - step(0.6, from_middle.x)) * (1.0 - step(0.78, from_middle.y));
		float has_windows = (1.0 - min(is_hall, 1.0)) * step(UV.y, wall_height - 0.35 * story) * (1.0 - smoothstep(0.35, 0.8, blur));
		color = mix(color, vec3(0.7), frame * has_windows * 0.8);
		color = mix(color, vec3(0.025, 0.035, 0.045), glass * has_windows);
		// Seen from far away the windows only darken the wall.
		color *= 1.0 - 0.25 * (1.0 - min(is_hall, 1.0)) * smoothstep(0.35, 0.8, blur);
		ROUGHNESS = mix(0.9, 0.15, glass * has_windows);
		SPECULAR = mix(0.2, 0.5, glass * has_windows);
		ALBEDO = color;
	}
}

void light() {
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * ATTENUATION * LIGHT_COLOR / PI * light_through_clouds(world_position.xz);
}
