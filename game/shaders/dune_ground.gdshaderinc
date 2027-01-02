// Colour of beach and dunes, shared by the ground and the marram grass on it. p: world x and z, the sea lies west.
uniform sampler2D noise_texture : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D soil_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D meadow_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec2 pilot = vec2(0.0);

float noise(vec2 p) { return texture(noise_texture, p).r; }

// 0 bare sand, 1 closed cover. Marram holds the top and the lee; the seaward face stays patchy.
float grass_cover(vec2 p, float height_m) {
	float patches = 0.6 * noise(p / 95.0) + 0.4 * noise(p / 21.0);
	float inland = smoothstep(-6.0, 14.0, p.x);
	float amount = mix(0.40, 0.68, inland) + 0.24 * smoothstep(9.0, 16.0, height_m) * (1.0 - inland);
	float cover = smoothstep(-0.13, 0.13, patches - 1.0 + amount) * smoothstep(3.6, 5.2, height_m + 2.0 * (patches - 0.5) + 3.0 * inland);
	// Trodden sand where the pilots stand, and their path down to the lee side.
	float trodden = smoothstep(2.5, 6.0, distance(p, pilot) + 3.0 * (patches - 0.5));
	float path = smoothstep(0.7, 1.6, abs(p.y - pilot.y - 5.0 * sin(p.x * 0.07)) + 1.2 * (patches - 0.5)) + step(p.x, pilot.x) + step(190.0, p.x);
	return cover * trodden * min(path, 1.0);
}

vec3 marram_color(vec2 p) {
	return mix(vec3(0.15, 0.175, 0.07), vec3(0.27, 0.24, 0.11), 0.55 * noise(p / 37.0) + 0.45 * noise(p / 8.0));
}

vec3 sand_color(vec2 p) {
	return mix(vec3(0.37, 0.285, 0.175), vec3(0.47, 0.375, 0.24), noise(p / 48.0)) * (0.82 + 0.36 * noise(p / 3.1));
}

vec3 ground_color(vec2 p, float height_m, vec3 normal, bool has_details, float view_distance, float far_woods) {
	return mix(sand_color(p), marram_color(p) * 0.75, grass_cover(p, height_m));
}
