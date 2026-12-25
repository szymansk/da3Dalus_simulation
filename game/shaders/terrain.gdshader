shader_type spatial;

#include "res://shaders/ground.gdshaderinc"
#include "res://shaders/sunlight.gdshaderinc"

uniform float far_woods = 0.0;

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
	vec3 color = ground_color(p, world_position.y, normalize(world_normal).y, distance_to_eye, far_woods);
	color *= 1.0 - 0.35 * steep * (1.0 - up.y);
	NORMAL = normalize((VIEW_MATRIX * vec4(up, 0.0)).xyz);
	ALBEDO = color;
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
}

void light() {
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * ATTENUATION * LIGHT_COLOR / PI * light_through_clouds(world_position.xz);
}
