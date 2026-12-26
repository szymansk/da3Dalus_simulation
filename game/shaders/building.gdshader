shader_type spatial;
render_mode cull_disabled;

// Coloured by vertex; tilted faces get roof tiles, walls get stained plaster.
#include "res://shaders/sunlight.gdshaderinc"

uniform sampler2D noise_texture : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D roof_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D roof_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D plaster_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D plaster_normal : repeat_enable, filter_linear_mipmap_anisotropic;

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
	vec3 along = vec3(level.x, 0.0, level.y);
	vec3 upward = normalize(vec3(0.0, 1.0, 0.0) - n * n.y + vec3(1e-5));
	if (slant < 0.95) {
		bool is_roof = slant > 0.35;
		float width = is_roof ? 1.2 : 2.0;
		vec2 uv = vec2(across, -world_position.y / sqrt(1.0 - slant * slant)) / width;
		vec2 bend = is_roof ? texture(roof_normal, uv).xy : texture(plaster_normal, uv).xy;
		color *= 2.0 * (is_roof ? texture(roof_texture, uv).rgb : texture(plaster_texture, uv).rgb);
		color *= is_roof ? 0.75 + 0.5 * stain : 0.82 + 0.32 * stain;
		bend = bend * 2.0 - 1.0;
		if (!FRONT_FACING) {
			n = -n;
		}
		n = normalize(n + (along * bend.x + upward * bend.y) * 0.8);
		NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	}
	color = mix(vec3(dot(color, vec3(0.3, 0.55, 0.15))), color, 0.8);
	ALBEDO = color;
	ROUGHNESS = 0.9;
}

void light() {
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * ATTENUATION * LIGHT_COLOR / PI * light_through_clouds(world_position.xz);
}
