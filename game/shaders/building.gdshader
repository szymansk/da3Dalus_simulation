shader_type spatial;
render_mode cull_disabled;

// Coloured by vertex; tilted faces get rows of roof tiles, walls get stained plaster.
#include "res://shaders/sunlight.gdshaderinc"

uniform sampler2D noise_texture : repeat_enable, filter_linear_mipmap_anisotropic;

varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = NORMAL;
}

void fragment() {
	vec3 color = COLOR.rgb * COLOR.rgb;
	vec3 n = normalize(world_normal);
	float slant = abs(n.y);
	vec2 level = normalize(vec2(-n.z, n.x) + vec2(1e-5));
	float across = dot(world_position.xz, level);
	float stain = texture(noise_texture, vec2(across, world_position.y) / 9.0).r;
	if (slant > 0.35 && slant < 0.95) {
		float row = world_position.y / (sqrt(1.0 - slant * slant) * 0.33);
		float column = across / 0.24 + 0.5 * floor(row);
		vec2 tile = vec2(fract(column), fract(row));
		float fade = 1.0 - smoothstep(25.0, 110.0, length(VERTEX));
		float shade = mix(0.55, 1.15, smoothstep(0.0, 0.35, tile.y)) * mix(0.75, 1.0, smoothstep(0.0, 0.18, tile.x) * smoothstep(1.0, 0.82, tile.x));
		float each = 0.8 + 0.4 * fract(sin(dot(floor(vec2(column, row)), vec2(12.98, 78.23))) * 43758.5);
		color *= mix(0.95, shade * each, fade) * (0.75 + 0.5 * stain);
	} else if (slant < 0.35) {
		color *= 0.82 + 0.32 * stain;
	}
	ALBEDO = color;
	ROUGHNESS = 0.9;
}

void light() {
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * ATTENUATION * LIGHT_COLOR / PI * light_through_clouds(world_position.xz);
}
