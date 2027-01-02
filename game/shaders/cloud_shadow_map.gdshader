shader_type canvas_item;
render_mode unshaded;

// Light that passes the clouds, seen along the sun, over a square around the airfield.
#include "res://shaders/cloud_shape.gdshaderinc"

uniform float map_size = 12000.0;
uniform vec3 sun_direction = vec3(0.4, 0.7, 0.5);

void fragment() {
	float height = cloud_base + 0.2 * cloud_depth;
	vec2 at = (UV - 0.5) * map_size + sun_direction.xz / sun_direction.y * height;
	float amount = layer_amount(at - cloud_drift, height);
	for (int i = 0; i < cumulus_count; i++) {
		amount = max(amount, cumulus[i].w * (1.0 - smoothstep(0.5, 1.2, length(at - cumulus[i].xy) / cumulus[i].z)));
	}
	COLOR = vec4(vec3(1.0 - 0.8 * smoothstep(0.25, 0.8, amount)), 1.0);
}
