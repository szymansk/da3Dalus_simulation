shader_type spatial;
render_mode cull_disabled, specular_disabled;

#include "res://shaders/sunlight.gdshaderinc"

uniform sampler2D foliage : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 wind = vec2(0.0);

varying vec3 tint;
varying vec2 place;
varying float is_leaf;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	place = origin.xz;
	is_leaf = COLOR.a;
	float strength = clamp(length(wind) / 10.0, 0.0, 1.5);
	vec2 direction = strength > 0.001 ? normalize(wind) : vec2(1.0, 0.0);
	float phase = origin.x * 0.13 + origin.z * 0.17;
	float sway = strength * VERTEX.y * VERTEX.y * (0.02 + 0.014 * sin(TIME * 1.7 + phase));
	float flutter = is_leaf * strength * 0.012 * sin(TIME * 6.0 + VERTEX.x * 40.0 + VERTEX.y * 31.0 + phase);
	VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(direction.x, 0.0, direction.y) * (sway + flutter) * length(MODEL_MATRIX[1].xyz);
	tint = COLOR.rgb * mix(1.0, 0.7 + 0.6 * INSTANCE_CUSTOM.x, is_leaf) * mix(vec3(1.15, 1.0, 0.8), vec3(0.9, 1.0, 1.0), INSTANCE_CUSTOM.y);
}

void fragment() {
	vec4 leaf = texture(foliage, UV);
	if (is_leaf > 0.5) {
		// Coarser mip levels lose coverage; raise the alpha so distant trees stay dense.
		float level = textureQueryLod(foliage, UV).x;
		ALPHA = leaf.a * (1.0 + 0.3 * level);
		ALPHA_SCISSOR_THRESHOLD = 0.45;
		ALBEDO = tint * leaf.rgb;
	} else {
		ALBEDO = tint;
	}
	ALBEDO = mix(vec3(dot(ALBEDO, vec3(0.3, 0.55, 0.15))), ALBEDO, 0.8);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	ROUGHNESS = 1.0;
}

void light() {
	float facing = dot(NORMAL, LIGHT);
	float wrapped = max((facing + 0.35 * is_leaf) / (1.0 + 0.35 * is_leaf), 0.0);
	float through = 0.35 * is_leaf * pow(max(dot(-VIEW, LIGHT), 0.0), 3.0);
	DIFFUSE_LIGHT += (wrapped + through) * ATTENUATION * LIGHT_COLOR / PI * light_through_clouds(place);
}
