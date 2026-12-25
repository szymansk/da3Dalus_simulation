// Horizontal extent of the clouds, shared by the sky and by the shadows on the ground.
uniform sampler3D cloud_noise : repeat_enable, filter_linear_mipmap;
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.3;
uniform float distant_cloud_cover : hint_range(0.0, 1.0) = 0.3;  // beyond the simulated thermals
uniform float cloud_base = 1000.0;
uniform float cloud_depth = 650.0;
uniform vec2 cloud_drift = vec2(0.0);
uniform vec4 cumulus[24];  // x, z of the centre, radius, growth 0..1
uniform int cumulus_count = 0;

// Rounds the steps between the texels, which would show as straight edges on large clouds.
float smooth_noise(vec3 at) {
	vec3 texel = at * 64.0 + 0.5;
	vec3 f = fract(texel);
	return texture(cloud_noise, (floor(texel) + f * f * f * (f * (f * 6.0 - 15.0) + 10.0) - 0.5) / 64.0).r;
}

float layer_amount(vec2 drifted, float height) {
	float cover = mix(cloud_cover, distant_cloud_cover, smoothstep(3000.0, 5000.0, length(drifted + cloud_drift)));
	float large = smooth_noise(vec3(drifted / 5200.0, 0.3));
	float medium = smooth_noise(vec3(drifted / 1700.0, height / 1900.0));
	float threshold = mix(0.78, 0.22, cover);
	return smoothstep(threshold, threshold + 0.18, 0.55 * large + 0.45 * medium) * step(0.01, cover);
}
