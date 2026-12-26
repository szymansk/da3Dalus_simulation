// Diffuse sunlight with cloud shadows. Needs "varying float cloud_light" set in vertex() or fragment().
uniform sampler2D cloud_shadow : filter_linear, repeat_disable, hint_default_white;
uniform float cloud_shadow_size = 12000.0;

float light_through_clouds(vec2 p) {
	return texture(cloud_shadow, p / cloud_shadow_size + 0.5).r;
}
