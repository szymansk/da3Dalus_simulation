shader_type spatial;

#include "res://shaders/ground.gdshaderinc"
#include "res://shaders/sunlight.gdshaderinc"

uniform float far_woods = 0.0;
uniform sampler2D rock_normal : repeat_enable, filter_linear_mipmap_anisotropic;

varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = NORMAL;
}

float relief(vec2 p) {
	return 60.0 * noise(p / 2300.0) + 22.0 * noise(p / 800.0);
}

void fragment() {
	vec2 p = world_position.xz;
	float distance_to_eye = length(VERTEX);
	vec3 up = normalize(world_normal);
	// Gullies and ledges on steep faces, finer than the mesh.
	float steep = smoothstep(0.1, 0.28, 1.0 - up.y);
	if (steep > 0.0) {
		vec2 along = vec2(p.x + world_position.y * 0.6, p.y - world_position.y * 0.5);
		float here = relief(along);
		vec2 fall = vec2(relief(along + vec2(12.0, 0.0)) - here, relief(along + vec2(0.0, 12.0)) - here) / 12.0;
		up = normalize(up - vec3(fall.x, 0.0, fall.y) * 1.6 * steep);
	}
	vec3 smooth_up = normalize(world_normal);
	vec3 color = ground_color(p, world_position.y, smooth_up, true, distance_to_eye, far_woods);
	float rocky = steep * smoothstep(60.0, 200.0, world_position.y);
	if (rocky > 0.01) {
		vec2 weight = smooth_up.xz * smooth_up.xz / max(dot(smooth_up.xz, smooth_up.xz), 1e-4);
		vec2 seen_along_x = vec2(p.y, -world_position.y), seen_along_z = vec2(p.x, -world_position.y);
		vec2 bend_x = texture(rock_normal, seen_along_x / 14.0).xy + texture(rock_normal, seen_along_x / 90.0).xy - 1.0;
		vec2 bend_z = texture(rock_normal, seen_along_z / 14.0).xy + texture(rock_normal, seen_along_z / 90.0).xy - 1.0;
		up = normalize(up + rocky * 0.9 * (weight.x * vec3(0.0, bend_x.y, bend_x.x) + weight.y * vec3(bend_z.x, bend_z.y, 0.0)));
	}
	color *= 1.0 - 0.35 * steep * (1.0 - up.y);
	NORMAL = normalize((VIEW_MATRIX * vec4(up, 0.0)).xyz);
	ALBEDO = color;
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
}

void light() {
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * ATTENUATION * LIGHT_COLOR / PI * light_through_clouds(world_position.xz);
}
